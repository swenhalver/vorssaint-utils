// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AVFoundation
import AppKit
import CoreMedia
import os

/// The two choices shown while the area is being picked. They write through to
/// preferences immediately, so the selection and Settings always start alike.
final class RecorderSelectionAudioOptions: ObservableObject {
    @Published var systemAudio: Bool {
        didSet { UserDefaults.standard.set(systemAudio, forKey: DefaultsKey.recorderSystemAudio) }
    }
    @Published var microphone: Bool {
        didSet { UserDefaults.standard.set(microphone, forKey: DefaultsKey.recorderMicrophone) }
    }

    init(defaults: UserDefaults = .standard) {
        systemAudio = defaults.bool(forKey: DefaultsKey.recorderSystemAudio)
        microphone = defaults.bool(forKey: DefaultsKey.recorderMicrophone)
    }
}

/// One recording, from the first frame to the closed file. Everything that
/// only exists while recording lives here and dies with it, so the service
/// itself keeps nothing running between recordings.
// Capture callbacks cross queues. Writer access is serialized by writerQueue;
// startup/stop ownership and audio selection use their gates/locks. Sources are
// stopped and drained before finalization; UI samplers run on the main actor.
private final class RecorderSession: NSObject, RecorderCaptureEngineDelegate, @unchecked Sendable {
    let take: RecorderTakeStore.Take
    let region: RecorderSupport.Region?
    var isAudioOnly: Bool { region == nil }
    private let engine = RecorderCaptureEngine()
    private let pauseClock: RecorderPauseClock
    private let microphone: RecorderMicrophoneCapture?
    private let capturesSystemAudio: Bool
    /// The Mac's sound read once per process, when the audio system grants
    /// one. Both it and the stream's audio run whenever the Mac's sound is
    /// wanted; which of the two the file receives is settled in `start()`.
    private var systemAudioTap: RecorderSystemAudioTap?
    private var audioDeviceWatch: RecorderAudioDeviceWatch?
    private let audioSelectionLock = NSLock()
    private var prefersTapAudio = false
    private var writesTapAudio: Bool {
        get { audioSelectionLock.withLock { prefersTapAudio } }
        set { audioSelectionLock.withLock { prefersTapAudio = newValue } }
    }
    /// Raised when a device or process change costs the tap its reader mid
    /// recording. One way, and read from the audio threads, so it is the flag
    /// type rather than a plain Bool.
    private let tapReaderLost = RecorderAudioFlag()
    /// Whether the stream heard sound at all, and whether it heard sound the
    /// tap was there to hear. They differ only for an app's tap, which can be
    /// built after the stream first hears the app.
    private let streamHeard = RecorderAudioFlag()
    private let streamHeardSinceTap = RecorderAudioFlag()
    private let pointer: RecorderPointerSampler?
    private let typing: RecorderTypingSampler?
    private let writerQueue = DispatchQueue(label: "com.vorssaint.recorder.writer",
                                            qos: .userInitiated)
    private let startGate = RecorderStartGate()
    /// Immutable for the whole session, which is what makes it safe to touch
    /// from the capture queue while the main thread watches the clock.
    private let writer: RecorderWriter

    private(set) var finalizationFailure: RecorderFailure?

    var onUnexpectedStop: ((RecorderFailure) -> Void)?
    var onMicrophoneUnavailable: (() -> Void)?

    init(take: RecorderTakeStore.Take,
          region: RecorderSupport.Region?,
          writer: RecorderWriter,
          pauseClock: RecorderPauseClock,
          capturesSystemAudio: Bool,
          capturesMicrophone: Bool) {
        self.take = take
        self.region = region
        self.writer = writer
        self.pauseClock = pauseClock
        self.capturesSystemAudio = capturesSystemAudio
        microphone = capturesMicrophone ? RecorderMicrophoneCapture() : nil
        pointer = region.map { RecorderPointerSampler(region: $0, pauseClock: pauseClock) }
        typing = region == nil ? nil : RecorderTypingSampler(pauseClock: pauseClock)
        super.init()
        engine.delegate = self
        microphone?.onSample = { [weak self] sampleBuffer in
            self?.append(sampleBuffer, kind: .microphone)
        }
        if isAudioOnly {
            microphone?.onUnavailable = { [weak self] in
                guard let self, self.startGate.isAuthorized else { return }
                self.onUnexpectedStop?(.microphoneUnavailable)
            }
        }
    }

    func start(frameRate: Int,
               capturesSystemAudio: Bool,
               excludedWindowNumbers: [Int]) async -> RecorderFailure? {
        guard startGate.begin() else { return .streamFailed }
        var started = false
        defer {
            if !started {
                audioDeviceWatch?.stop()
                audioDeviceWatch = nil
            }
            startGate.finish()
        }
        if isAudioOnly {
            audioDeviceWatch = RecorderAudioDeviceWatch.start(microphone: microphone != nil,
                                                              systemAudio: capturesSystemAudio) { [weak self] in
                guard let self, self.startGate.isAuthorized else { return }
                self.onUnexpectedStop?(.audioDeviceChanged)
            }
            guard audioDeviceWatch != nil else {
                _ = startGate.claimStartFailure()
                return .streamFailed
            }
        }
        guard writer.start() else {
            _ = startGate.claimStartFailure()
            return .writerFailed
        }
        if capturesSystemAudio {
            systemAudioTap = await RecorderSystemAudioTap.make(hearing: region.flatMap(Self.windowOwner))
        }
        let tap = systemAudioTap
        // A tap that has not yet heard sound on this Mac may be waiting on a
        // permission, and it answers that with silence, not an error. The
        // stream's sound is written until the tap has proven itself.
        writesTapAudio = tap != nil
            && UserDefaults.standard.bool(forKey: DefaultsKey.recorderSystemAudioTapVerified)
        tap?.onSample = { [weak self] sampleBuffer in
            self?.appendTapSample(sampleBuffer)
        }
        tap?.onReaderLost = { [weak self] in self?.tapReaderLost.raise() }
        if isAudioOnly {
            tap?.onDeviceChange = { [weak self] in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.startGate.isAuthorized else { return }
                    self.onUnexpectedStop?(.audioDeviceChanged)
                }
            }
        }
        if region != nil || capturesSystemAudio {
            if let failure = await engine.start(region: region,
                                                frameRate: frameRate,
                                                capturesSystemAudio: capturesSystemAudio,
                                                excludedWindowNumbers: excludedWindowNumbers,
                                                willStartCapture: { [writerQueue, writer] time in
                                                    writerQueue.sync { writer.beginSession(at: time) }
                                                },
                                                isCancelled: { [weak self] in
                                                    self?.startGate.isAuthorized != true
                                                }) {
                await tap?.stop()
                cancelFailedStartIfEmpty()
                return failure
            }
        } else {
            writerQueue.sync { writer.beginSession(at: CMClockGetTime(CMClockGetHostTimeClock())) }
        }
        guard startGate.isAuthorized else {
            await tap?.stop()
            await engine.stop()
            return .streamFailed
        }
        // The tap starts before the microphone so the Mac's sound has the
        // shortest possible gap at the head of the file while it comes up.
        let clock = CMClockGetHostTimeClock()
        if let tap {
            let started = await tap.start(synchronizingTo: clock)
            // A trusted tap that could not build a reader this time (no output
            // device, or a permission just revoked) would otherwise leave the
            // file's sound silent, since the stream's copy is being dropped.
            if writesTapAudio, !started { writesTapAudio = false }
        }
        guard startGate.isAuthorized else {
            await tap?.stop()
            await engine.stop()
            return .streamFailed
        }
        if let microphone {
            if await microphone.start(synchronizingTo: clock) == false {
                if isAudioOnly {
                    await tap?.stop()
                    await microphone.stop()
                    await engine.stop()
                    cancelFailedStartIfEmpty()
                    return .microphoneUnavailable
                }
                onMicrophoneUnavailable?()
            }
            guard startGate.isAuthorized else {
                await tap?.stop()
                await microphone.stop()
                await engine.stop()
                return .streamFailed
            }
        }
        // This method is nonisolated and async, so its body runs on the
        // cooperative pool however main-actor the caller was (SE-0338). The
        // two samplers install AppKit event monitors, which belong to the
        // main thread's dispatch, so they are started and stopped there.
        if !isAudioOnly {
            await MainActor.run {
                pointer?.start()
                typing?.start()
            }
        }
        started = true
        return nil
    }

    var hasCapturedAudio: Bool {
        isAudioOnly && writerQueue.sync { writer.hasAnyMedia }
    }

    private func cancelFailedStartIfEmpty() {
        // The system stream may deliver audio before microphone startup fails.
        // Leave that writer available to Stop after its sources have drained.
        if !hasCapturedAudio, startGate.claimStartFailure() {
            writerQueue.sync { writer.cancel() }
        }
    }

    /// The app whose window is being recorded, so the sound follows the
    /// picture. Nothing for a display, and nothing for a window of our own:
    /// this process plays the volume mixer's re-render of every other app.
    private static func windowOwner(of region: RecorderSupport.Region) -> pid_t? {
        RecorderSupport.systemAudioApp(
            windowOwner: region.windowID.flatMap(WindowServerSupport.ownerProcessID(ofWindowID:)),
            ownProcess: ProcessInfo.processInfo.processIdentifier)
    }

    var isPaused: Bool { pauseClock.isPaused }

    func pause(at time: CFTimeInterval) -> Bool {
        pauseClock.pause(at: time)
    }

    func resume(at time: CFTimeInterval) -> Bool {
        pauseClock.resume(at: time)
    }

    func elapsed(at time: CFTimeInterval) -> Double {
        pauseClock.elapsed(at: time)
    }

    /// Stops the stream first and waits for it, so the file is closed knowing
    /// no further frame can arrive.
    func stop() async -> Bool {
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        let ownsFinalization = startGate.cancelAndClaimStop()
        await startGate.waitUntilFinished()
        guard ownsFinalization else { return false }
        audioDeviceWatch?.stop()
        audioDeviceWatch = nil
        let tap = systemAudioTap
        async let tapStop: Void = { if let tap { await tap.stop() } }()
        if let microphone {
            async let microphoneStop: Void = microphone.stop()
            await engine.stop()
            await microphoneStop
        } else {
            await engine.stop()
        }
        await tapStop
        // A tap that lost its reader was cut short by a device or process
        // change, not by a missing permission, so this recording proves
        // nothing either way.
        if let tap, !tapReaderLost.value {
            UserDefaults.standard.set(
                RecorderSupport.trustsSystemAudioTap(previously: writesTapAudio,
                                                     tapHeardSound: tap.heardSound,
                                                     streamHeardSound: streamHeardSound(against: tap)),
                forKey: DefaultsKey.recorderSystemAudioTapVerified)
        }
        let (track, typingTrack): (RecorderPointerTrack?, RecorderTypingTrack?) = isAudioOnly
            ? (nil, nil) : await MainActor.run { (pointer?.stop(), typing?.stop()) }
        writerQueue.sync {}
        let hasMedia = writer.hasRequiredMedia
        let written = await writer.finish(at: end)
        if written, isAudioOnly, !hasMedia {
            finalizationFailure = .noMedia
        } else if !written {
            finalizationFailure = isAudioOnly && !hasMedia && !writer.didFail ? .noMedia : .writerFailed
        }
        if written, let track, !track.isEmpty {
            try? track.encoded().write(to: take.pointerURL, options: .atomic)
        }
        if written, let typingTrack, !typingTrack.isEmpty, let data = typingTrack.encoded() {
            try? data.write(to: take.typingURL, options: .atomic)
        }
        return written
    }

    /// Whether the stream heard sound the tap should have heard too. An app's
    /// tap that never ran through a recording in which the stream heard the
    /// app cannot hear that app at all, so all of the stream's sound counts
    /// against it, as against the whole Mac's tap.
    private func streamHeardSound(against tap: RecorderSystemAudioTap) -> Bool {
        tap.ranPipeline ? streamHeardSinceTap.value : streamHeard.value
    }

    func captureEngine(_ engine: RecorderCaptureEngine,
                       didOutput sampleBuffer: CMSampleBuffer,
                       of kind: RecorderCaptureEngine.Kind) {
        if kind == .systemAudio {
            // The stream keeps listening even when the tap is written: a tap
            // that stays silent through sound the stream heard has lost its
            // permission, and the next recording goes back to the stream.
            if !streamHeardSinceTap.value, RecorderAudioProbe.containsSound(sampleBuffer) {
                streamHeard.raise()
                let tap = systemAudioTap
                let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                if RecorderSupport.streamSoundCountsAgainstTap(at: time,
                                                               hearsOneApp: tap?.hearsOneApp == true,
                                                               pipelineStart: tap?.pipelineStart ?? 0) {
                    streamHeardSinceTap.raise()
                }
            }
            if writesTapAudio, !tapReaderLost.value { return }
        }
        append(sampleBuffer, kind: kind)
    }

    private func appendTapSample(_ sampleBuffer: CMSampleBuffer) {
        guard writesTapAudio, !tapReaderLost.value else { return }
        append(sampleBuffer, kind: .systemAudio)
    }

    func captureEngine(_ engine: RecorderCaptureEngine, didStopWith failure: RecorderFailure) {
        onUnexpectedStop?(failure)
    }

    private func append(_ sampleBuffer: CMSampleBuffer, kind: RecorderCaptureEngine.Kind) {
        writerQueue.async { [writer] in
            writer.append(sampleBuffer, kind: kind)
        }
    }
}

/// The screen recorder: picks an area the same way the screenshot tool does,
/// records it with either optional sound source, and leaves a video file behind.
///
/// At rest it holds no recorder resource; the shared capture service owns the
/// optional global shortcut. The stream, writer, floating indicator and the
/// one timer that draws elapsed time are created only while recording.
final class ScreenRecorderService: ObservableObject {
    static let shared = ScreenRecorderService()

    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsedSeconds = 0
    private var session: RecorderSession?
    private var indicator: RecorderIndicator?
    @Published private(set) var recoverableAudio: [RecorderTakeStore.Take] = []
    private var recoveryRefresh = 0
    private var editors: [RecorderEditorController] = []
    /// Stopped recordings waiting in the corner, the way the system's do.
    private var thumbnails: [RecorderThumbnailController] = []
    /// Takes being written out as recorded, kept from the sweep meanwhile
    /// and saved at once if the app quits before the export ends.
    private var savingExports: [UUID: RecorderQuickExport] = [:]
    private var terminationObserver: NSObjectProtocol?
    /// When Stop was last pressed, for the log's account of how long the
    /// clipboard and the file took.
    private var stopPressedAt: CFTimeInterval?
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "vorssaint",
                                    category: "recorder")
    private var mediaOwnedEditorIDs: Set<ObjectIdentifier> = []
    private var elapsedTimer: Timer?
    private var countdown: DispatchWorkItem?
    private var countdownRemaining = 0
    private var pendingStartGeneration = 0
    private var isPendingAudioStart = false
    private var isTerminating = false
    private let pendingAudioWork = DispatchGroup()
    @Published private var isAwaitingMicrophone = false
    @Published private var isPreparingRecording = false
    private var sleepActivity: NSObjectProtocol?
    /// Set while a stop is being finalized, so a second press of the shortcut
    /// cannot start a recording on top of one still closing its file.
    @Published private var isFinishing = false
    private var videoQuitDeadline: SuspendingClock.Instant?
    /// Set while the disk is being asked how much room is left, so a slow
    /// answer cannot pile the next second's question on top of it.
    private var isCheckingDisk = false

    private var strings: RecorderFeatureStrings {
        FeatureStrings.recorder(L10n.shared.language)
    }

    private init() {
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            for export in self.savingExports.values {
                self.saveSynchronously(export.take, export: export)
            }
            self.savingExports.removeAll()
        }
    }

    // MARK: - Preferences

    func syncWithPreferences() {
        guard AppFeature.screenRecorder.isAvailable else {
            teardownSurfaces()
            return
        }
        sweepTakes()
    }

    /// Uninstalling the feature in the hub has to take everything off the
    /// screen, but a recording in progress still finishes into a file: losing
    /// what was already recorded would be worse than the delay.
    private func teardownSurfaces() {
        invalidatePendingStart()
        let recorderOwnedEditors = editors.filter {
            !mediaOwnedEditorIDs.contains(ObjectIdentifier($0))
        }
        for editor in recorderOwnedEditors {
            editor.close()
        }
        // A waiting thumbnail is a finished recording: it saves rather than
        // disappearing with the feature.
        thumbnails.forEach { $0.commit() }
        if session != nil {
            stop()
        }
    }

    // MARK: - Editor

    @discardableResult
    func openEditor(with take: RecorderTakeStore.Take,
                    owner: AppFeature = .screenRecorder,
                    alreadySaved: Bool = false) -> Bool {
        guard owner.isAvailable else { return false }
        WindowActivationPolicy.retain()
        let editor = RecorderEditorController(take: take, alreadySaved: alreadySaved)
        editors.append(editor)
        if owner == .mediaTools { mediaOwnedEditorIDs.insert(ObjectIdentifier(editor)) }
        editor.show()
        return true
    }

    func editorDidClose(_ editor: RecorderEditorController) {
        guard editors.contains(where: { $0 === editor }) else { return }
        editors.removeAll { $0 === editor }
        mediaOwnedEditorIDs.remove(ObjectIdentifier(editor))
        WindowActivationPolicy.release()
    }

    func closeEditors(ownedBy owner: AppFeature) {
        guard owner == .mediaTools else { return }
        let targets = editors.filter { mediaOwnedEditorIDs.contains(ObjectIdentifier($0)) }
        for editor in targets { editor.close() }
    }

    // MARK: - Entry

    /// The one control the shortcut, the panel tile and the command bar all
    /// use: it starts when nothing is running and stops when something is.
    func toggle() {
        if stopOrCancelActiveCapture() { return }
        ScreenCaptureService.shared.capture(initial: .recording)
    }

    func recordAudio(systemAudio: Bool, microphone: Bool) {
        guard !isTerminating, AppFeature.screenRecorder.isAvailable, !hasActiveCapture,
              systemAudio || microphone else { return }
        guard RecorderSupport.canStart(freeBytes: RecorderTakeStore.shared.freeBytes()) else {
            reportNoSpace()
            return
        }
        // A new recording sends the last one's thumbnail on its way first.
        thumbnails.forEach { $0.commit() }
        pendingStartGeneration &+= 1
        let generation = pendingStartGeneration
        if microphone, Permissions.shared.microphone != .granted {
            guard Permissions.shared.microphone == .undetermined else {
                report(.microphoneUnavailable)
                return
            }
            isAwaitingMicrophone = true
            isPendingAudioStart = true
            Permissions.shared.requestMicrophone { [weak self] granted in
                guard let self, self.pendingStartIsAuthorized(generation) else { return }
                self.isPendingAudioStart = false
                self.isAwaitingMicrophone = false
                if granted { self.recordAudio(systemAudio: systemAudio, microphone: microphone) }
                else { self.report(.microphoneUnavailable) }
            }
            return
        }
        let container = RecorderTakeStore.AudioContainer(systemAudio: systemAudio, microphone: microphone)
        guard let take = RecorderTakeStore.shared.makeTake(audioContainer: container) else {
            report(.writerFailed)
            return
        }
        let clock = RecorderPauseClock()
        let url = take.videoURL
        isPreparingRecording = true
        isPendingAudioStart = true
        pendingAudioWork.enter()
        RecorderWriter.prepare(url: url, pixelSize: .zero, audioOnly: true, frameRate: 1,
            capturesSystemAudio: systemAudio, capturesMicrophone: microphone, pauseClock: clock) { [weak self, pendingAudioWork] writer in
            defer { pendingAudioWork.leave() }
            guard let self, self.pendingStartIsAuthorized(generation), self.session == nil,
                  !self.isFinishing else {
                writer?.cancel()
                RecorderTakeStore.shared.delete(take)
                return
            }
            self.isPreparingRecording = false
            self.isPendingAudioStart = false
            guard let writer else {
                RecorderTakeStore.shared.delete(take)
                self.report(.writerFailed)
                return
            }
            let session = RecorderSession(take: take, region: nil, writer: writer,
                pauseClock: clock, capturesSystemAudio: systemAudio, capturesMicrophone: microphone)
            self.startPreparedRecording(session, frameRate: 1, capturesSystemAudio: systemAudio,
                                        generation: generation)
        }
    }

    var hasActiveCapture: Bool {
        isRecording || session != nil || countdown != nil || isAwaitingMicrophone
            || isPreparingRecording || isFinishing
    }

    /// A pending video start, including the prompt before the first tick.
    var countdownIsPending: Bool {
        countdown != nil || (isAwaitingMicrophone && !isPendingAudioStart)
    }

    func stopOrCancelActiveCapture() -> Bool {
        if isRecording || session != nil {
            stop()
            return true
        }
        if countdown != nil {
            invalidatePendingStart()
            return true
        }
        if isAwaitingMicrophone || isPreparingRecording {
            invalidatePendingStart()
            return true
        }
        return isFinishing
    }

    func prepareForSelection() -> Bool {
        guard !isTerminating, AppFeature.screenRecorder.isAvailable, !isFinishing,
              session == nil, countdown == nil, !isAwaitingMicrophone,
              !isPreparingRecording else { return false }
        guard Permissions.shared.screenRecording else {
            Permissions.shared.requestScreenRecording()
            return false
        }
        guard Permissions.shared.accessibility else {
            Permissions.shared.requestAccessibility()
            return false
        }
        guard RecorderSupport.canStart(freeBytes: RecorderTakeStore.shared.freeBytes()) else {
            reportNoSpace()
            return false
        }
        return true
    }

    /// `delay` is the countdown the capture toolbar decided on, zero for none.
    /// Without one the Settings countdown runs.
    func record(_ region: RecorderSupport.Region,
                audioOptions: RecorderSelectionAudioOptions,
                delay: Int? = nil) {
        guard prepareForSelection() else { return }
        // A new recording sends the last one's thumbnail on its way first.
        thumbnails.forEach { $0.commit() }
        let indicator = RecorderIndicator(
            onPause: { [weak self] in self?.togglePause() },
            onStop: { [weak self] in self?.stop() },
            onCancel: { [weak self] in _ = self?.stopOrCancelActiveCapture() })
        indicator.showRegionGuide(for: region)
        self.indicator = indicator
        pendingStartGeneration &+= 1
        let generation = pendingStartGeneration
        prepareCountdown(for: region, wantsMicrophone: audioOptions.microphone,
                         delay: delay, generation: generation)
    }

    private func prepareCountdown(for region: RecorderSupport.Region,
                                  wantsMicrophone: Bool,
                                  delay: Int? = nil,
                                  generation: Int) {
        guard pendingStartIsAuthorized(generation) else { return }
        guard wantsMicrophone else {
            startCountdown(for: region, delay: delay, generation: generation)
            return
        }
        switch Permissions.shared.microphone {
        case .granted:
            startCountdown(for: region, delay: delay, generation: generation)
        case .undetermined:
            isAwaitingMicrophone = true
            Permissions.shared.requestMicrophone { [weak self] granted in
                guard let self, self.pendingStartIsAuthorized(generation) else { return }
                self.isAwaitingMicrophone = false
                if !granted {
                    QuickToolHUD.show(icon: "mic.slash",
                                      message: self.strings.microphoneUnavailableHUD)
                }
                self.startCountdown(for: region, delay: delay, generation: generation)
            }
        case .denied, .unknown:
            QuickToolHUD.show(icon: "mic.slash", message: strings.microphoneUnavailableHUD)
            startCountdown(for: region, delay: delay, generation: generation)
        }
    }

    // MARK: - Countdown

    private func startCountdown(for region: RecorderSupport.Region, delay: Int?, generation: Int) {
        guard pendingStartIsAuthorized(generation), session == nil, !isFinishing else { return }
        let delay = ScreenshotSupport.sanitizedDelay(
            delay ?? UserDefaults.standard.integer(forKey: DefaultsKey.recorderCountdown))
        guard delay > 0 else {
            beginRecording(region: region, generation: generation)
            return
        }
        countdownRemaining = delay
        indicator?.setCountdownCancelsOnEscape(true)
        tickCountdown(region: region, generation: generation)
    }

    private func tickCountdown(region: RecorderSupport.Region, generation: Int) {
        guard pendingStartIsAuthorized(generation) else { return }
        guard countdownRemaining > 0 else {
            countdown = nil
            indicator?.setCountdownCancelsOnEscape(false)
            QuickToolHUD.endCountdown(for: .recording)
            beginRecording(region: region, generation: generation)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.countdown != nil, self.pendingStartGeneration == generation else { return }
            guard self.pendingStartIsAuthorized(generation) else {
                self.invalidatePendingStart()
                return
            }
            self.countdownRemaining -= 1
            self.tickCountdown(region: region, generation: generation)
        }
        countdown = work
        QuickToolHUD.showCountdown(countdownRemaining, for: .recording) { [weak self] in
            // Only this start's countdown: a late click must never stop the
            // recording it was counting down to.
            guard let self, self.countdown != nil, self.pendingStartGeneration == generation else { return }
            self.invalidatePendingStart()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    // MARK: - Recording

    private func beginRecording(region: RecorderSupport.Region, generation: Int) {
        guard pendingStartIsAuthorized(generation), session == nil,
              !isFinishing, let take = RecorderTakeStore.shared.makeTake() else {
            indicator?.hide()
            indicator = nil
            QuickToolHUD.show(icon: "record.circle", message: strings.recordFailed)
            return
        }
        let defaults = UserDefaults.standard
        let frameRate = RecorderSupport.sanitizedFrameRate(
            defaults.integer(forKey: DefaultsKey.recorderFrameRate))
        let capturesSystemAudio = defaults.bool(forKey: DefaultsKey.recorderSystemAudio)
        let capturesMicrophone = defaults.bool(forKey: DefaultsKey.recorderMicrophone)
            && Permissions.shared.microphone == .granted
        let pauseClock = RecorderPauseClock()
        isPreparingRecording = true
        RecorderWriter.prepare(url: take.videoURL, pixelSize: region.pixelSize, frameRate: frameRate,
                               capturesSystemAudio: capturesSystemAudio,
                               capturesMicrophone: capturesMicrophone, pauseClock: pauseClock) { [weak self] writer in
            guard let self, self.pendingStartIsAuthorized(generation), self.session == nil,
                  !self.isFinishing else {
                writer?.cancel()
                RecorderTakeStore.shared.delete(take)
                return
            }
            self.isPreparingRecording = false
            guard let writer else {
                self.indicator?.hide()
                self.indicator = nil
                RecorderTakeStore.shared.delete(take)
                QuickToolHUD.show(icon: "record.circle", message: self.strings.recordFailed)
                return
            }
            let session = RecorderSession(take: take, region: region, writer: writer,
                                          pauseClock: pauseClock, capturesSystemAudio: capturesSystemAudio,
                                          capturesMicrophone: capturesMicrophone)
            self.startPreparedRecording(session, frameRate: frameRate,
                                        capturesSystemAudio: capturesSystemAudio, generation: generation)
        }
    }

    private func startPreparedRecording(_ session: RecorderSession, frameRate: Int,
                                        capturesSystemAudio: Bool, generation: Int) {
        let take = session.take
        let region = session.region
        session.onUnexpectedStop = { [weak self, weak session] failure in
            guard let self, let session, self.session === session, !self.isFinishing else { return }
            if session.isAudioOnly { self.report(failure) }
            // The stream ended without being asked to. Whatever was recorded
            // is still worth keeping, so this closes the file rather than
            // throwing the take away.
            self.stop(reason: session.isAudioOnly && failure == .audioDeviceChanged
                ? self.strings.audioDeviceChangedHUD : nil, interrupted: true)
        }
        session.onMicrophoneUnavailable = { [weak self] in
            guard let self else { return }
            QuickToolHUD.show(icon: "mic.slash", message: self.strings.microphoneUnavailableHUD)
        }
        self.session = session

        // The indicator goes up BEFORE the stream is asked to start, because
        // the capture filter names the windows it leaves out and can only name
        // the ones that already exist. Everything else this app shows stays in
        // the picture.
        let indicator = indicator ?? RecorderIndicator(
            onPause: { [weak self] in self?.togglePause() },
            onStop: { [weak self] in self?.stop() },
            onCancel: { [weak self] in _ = self?.stopOrCancelActiveCapture() })
        indicator.show(on: region.flatMap { region in NSScreen.screens.first { $0.displayID == region.displayID } },
                       tooltip: strings.indicatorTooltip,
                       pauseTooltip: strings.pauseButton,
                       resumeTooltip: strings.resumeButton,
                       stopTooltip: strings.stopButton)
        indicator.update(elapsed: RecorderSupport.elapsedLabel(seconds: 0))
        self.indicator = indicator

        Task { @MainActor [weak self] in
            guard let self else { return }
            // The selection panels have just left the screen; the stream is
            // told to start only once the window server has caught up, so the
            // first frames are of the desktop and not of a fading overlay.
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard self.session === session,
                  self.pendingStartIsAuthorized(generation) else { return }
            // Recording is exempt from the screenshot visibility preference,
            // so editors and pins stay out of the stream either way.
            var chrome = Set(ScreenshotService.shared
                .protectedWindowIDsForCapture(honoursVisibilityPreference: false)
                .map(Int.init))
            chrome.formUnion(indicator.excludedWindowNumbers)
            if let number = QuickToolHUD.currentWindowNumber { chrome.insert(number) }
            let failure = await session.start(frameRate: frameRate,
                                              capturesSystemAudio: capturesSystemAudio,
                                              excludedWindowNumbers: Array(chrome))
            guard self.session === session, !self.isFinishing,
                  self.pendingStartIsAuthorized(generation) else { return }
            if let failure {
                if session.hasCapturedAudio {
                    self.report(failure)
                    self.stop(interrupted: true)
                    return
                }
                self.session = nil
                self.indicator?.hide()
                self.indicator = nil
                RecorderTakeStore.shared.delete(take)
                self.report(failure)
                return
            }
            self.recordingDidStart()
        }
    }

    private func pendingStartIsAuthorized(_ generation: Int) -> Bool {
        RecorderSupport.pendingStartIsAuthorized(
            requestGeneration: generation,
            currentGeneration: pendingStartGeneration,
            featureIsAvailable: AppFeature.screenRecorder.isAvailable)
    }

    private func invalidatePendingStart() {
        pendingStartGeneration &+= 1
        isAwaitingMicrophone = false
        isPreparingRecording = false
        isPendingAudioStart = false
        if let countdown {
            countdown.cancel()
            self.countdown = nil
            countdownRemaining = 0
            QuickToolHUD.endCountdown(for: .recording)
        }
        indicator?.hide()
        indicator = nil
    }

    private func recordingDidStart() {
        isRecording = true
        isPaused = false
        elapsedSeconds = Int(session?.elapsed(at: CACurrentMediaTime()) ?? 0)
        indicator?.update(elapsed: RecorderSupport.elapsedLabel(seconds: elapsedSeconds))
        sleepActivity = ProcessInfo.processInfo.beginActivity(
            options: .idleSystemSleepDisabled,
            reason: "Recording the screen")

        let timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tickElapsed()
        }
        timer.tolerance = 0.1
        elapsedTimer = timer
    }

    private func tickElapsed() {
        guard isRecording, let session else { return }
        elapsedSeconds = Int(session.elapsed(at: CACurrentMediaTime()))
        indicator?.update(elapsed: RecorderSupport.elapsedLabel(seconds: elapsedSeconds))
        checkDiskSpace()
    }

    func togglePause() {
        guard isRecording, let session else { return }
        let now = CACurrentMediaTime()
        if session.isPaused {
            guard session.resume(at: now) else { return }
            isPaused = false
        } else {
            guard session.pause(at: now) else { return }
            isPaused = true
        }
        elapsedSeconds = Int(session.elapsed(at: now))
        indicator?.update(elapsed: RecorderSupport.elapsedLabel(seconds: elapsedSeconds))
        indicator?.update(paused: isPaused)
    }

    /// A recording that fills the disk is a much worse failure than one that
    /// stopped early, so the free space is checked while it runs. Asking the
    /// system how much room is left has to account for purgeable files, which
    /// makes it slow enough that it can never ride the main thread: only the
    /// decision to stop comes back.
    private func checkDiskSpace() {
        guard !isCheckingDisk, let asked = session?.take.id else { return }
        isCheckingDisk = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let low = RecorderSupport.shouldStopForDisk(
                freeBytes: RecorderTakeStore.shared.freeBytes())
            DispatchQueue.main.async {
                guard let self else { return }
                self.isCheckingDisk = false
                // The answer belongs to the recording that asked for it: one
                // that lands late says nothing about the one running now.
                guard low, self.isRecording, self.session?.take.id == asked else { return }
                self.stop(reason: self.strings.stoppedNoSpaceHUD)
            }
        }
    }

    // MARK: - Stopping

    func stop(reason: String? = nil, interrupted: Bool = false) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.stop(reason: reason, interrupted: interrupted) }
            return
        }
        guard let session, !isFinishing else {
            if isPreparingRecording { invalidatePendingStart() }
            return
        }
        let cancelsAudioStartup = session.isAudioOnly && !isRecording && !interrupted
        // The clipboard has the recording from this moment, as a link to
        // the place its file is about to be saved: closing the capture and
        // writing the file out come after, and the file takes that place
        // whole when it is ready.
        let pressed = CACurrentMediaTime()
        stopPressedAt = pressed
        let defaults = UserDefaults.standard
        // Cut short, the recording is kept as captured, under its own kind.
        let cutShort = reason != nil || !AppFeature.screenRecorder.isAvailable
        let copiesLink = RecorderSupport.copiesLinkOnStop(
            copiesToClipboard: ScreenshotSupport.capturesCopyToClipboard(in: defaults),
            recording: isRecording,
            audioOnly: session.isAudioOnly,
            cutShort: cutShort,
            showsThumbnail: defaults.bool(forKey: DefaultsKey.recorderFloatingThumbnail),
            opensEditor: defaults.bool(forKey: DefaultsKey.recorderOpenEditor))
        let link = copiesLink
            ? CaptureClipboardLink(to: Self.saveDestination(
                strings: strings,
                fileExtension: cutShort ? session.take.videoURL.pathExtension : "mp4"))
            : nil
        if link != nil {
            Self.log.info("Recording's link on the clipboard \(CACurrentMediaTime() - pressed, format: .fixed(precision: 3)) s after Stop")
        }
        isFinishing = true
        invalidatePendingStart()
        endRecordingSurfaces()

        if session.isAudioOnly {
            pendingAudioWork.enter()
            // Quit may already be in an AppKit modal loop nested in a main-queue
            // callback, including when the user pressed Stop just before Quit.
            Task.detached(priority: .userInitiated) { [weak self, pendingAudioWork] in
                let written = await session.stop()
                RecorderWriter.onMainRunLoop {
                    defer { pendingAudioWork.leave() }
                    self?.finishStop(session, written: written, cancelsAudioStartup: cancelsAudioStartup, reason: reason)
                }
            }
        } else {
            Task { @MainActor [weak self] in
                let written = await session.stop()
                guard let self else {
                    link?.withdraw()
                    return
                }
                self.finishStop(session, written: written, cancelsAudioStartup: false, reason: reason,
                                link: link)
            }
        }
    }

    private func finishStop(_ session: RecorderSession, written: Bool,
                            cancelsAudioStartup: Bool, reason: String?,
                            link: CaptureClipboardLink? = nil) {
        func releaseSession() {
            self.session = nil
            isFinishing = false
        }
        if session.isAudioOnly { releaseSession() }
        if isTerminating, session.isAudioOnly {
            // A session may have received samples before its start callback
            // reached the UI. Keep the finalized private master for recovery.
            if !written, cancelsAudioStartup, session.finalizationFailure == .noMedia {
                RecorderTakeStore.shared.delete(session.take)
            } else {
                RecorderTakeStore.shared.finishAudioCapture(session.take, written: written)
            }
            return
        }
        if cancelsAudioStartup {
            RecorderTakeStore.shared.delete(session.take)
        } else if written {
            if session.isAudioOnly { RecorderTakeStore.shared.finishAudioCapture(session.take, written: true) }
            let warning = session.finalizationFailure == .noMedia ? strings.audioNoMedia : nil
            deliver(session.take, audioOnly: session.isAudioOnly, reason: reason ?? warning,
                    displayID: session.region?.displayID, link: link)
        } else {
            link?.withdraw()
            if session.isAudioOnly {
                RecorderTakeStore.shared.finishAudioCapture(session.take, written: false)
                refreshRecoverableAudio()
            } else {
                RecorderTakeStore.shared.delete(session.take)
            }
            report(session.finalizationFailure ?? .writerFailed)
        }
        // Keep video protected through delivery, including any synchronous
        // callbacks from showing the editor or reporting a failed save.
        if !session.isAudioOnly {
            videoQuitDeadline = nil
            releaseSession()
        }
        sweepTakes()
    }

    func shouldCancelTerminationForVideo() -> Bool {
        guard RecorderSupport.shouldCancelVideoQuit(isFinishing: isFinishing,
                                                    isAudioOnly: session?.isAudioOnly,
                                                    deadline: &videoQuitDeadline) else { return false }
        QuickToolHUD.show(icon: "record.circle", message: strings.exportingLabel)
        return true
    }

    func beginTermination() -> Bool {
        isTerminating = true
        if isPendingAudioStart || countdownIsPending { invalidatePendingStart() }
        if session?.isAudioOnly == true { stop() }
        return pendingAudioWork.wait(timeout: .now()) != .success
    }

    func finishAudioBeforeTermination(_ completion: @escaping () -> Void) {
        guard pendingAudioWork.wait(timeout: .now()) != .success else {
            completion()
            return
        }
        pendingAudioWork.notify(queue: .global(qos: .userInitiated)) {
            RecorderWriter.onMainRunLoop(completion)
        }
    }

    func cancelTermination() {
        isTerminating = false
        if AppFeature.screenRecorder.isAvailable { refreshRecoverableAudio() }
    }

    private func endRecordingSurfaces() {
        isRecording = false
        isPaused = false
        elapsedTimer?.invalidate()
        elapsedTimer = nil
        if let sleepActivity {
            ProcessInfo.processInfo.endActivity(sleepActivity)
            self.sleepActivity = nil
        }
    }

    // MARK: - Output

    /// A finished recording waits in the corner as a thumbnail, the way the
    /// system recorder's does, opens in the editor, where trim, sound and
    /// format are decided, or goes straight to a file. A recording cut short
    /// by a nearly full disk is kept exactly as captured: writing it out
    /// again would need room the disk does not have. A sound-only recording
    /// has no picture for a thumbnail or the editor, so it is saved at once.
    ///
    /// `link` is the clipboard's link to this recording, copied when Stop
    /// was pressed. Whichever way the recording is saved puts the file where
    /// it says, and the editor, which copies only when told to, withdraws it.
    private func deliver(_ take: RecorderTakeStore.Take, audioOnly: Bool, reason: String?,
                         displayID: CGDirectDisplayID?, link: CaptureClipboardLink? = nil) {
        if audioOnly {
            saveAudio(take, reason: reason)
            return
        }
        let defaults = UserDefaults.standard
        if reason == nil, AppFeature.screenRecorder.isAvailable {
            if defaults.bool(forKey: DefaultsKey.recorderFloatingThumbnail),
               let thumbnail = RecorderThumbnailController(take: take, displayID: displayID ?? CGMainDisplayID(),
                                                           link: link) {
                thumbnail.onFinish = { [weak self] finished in
                    self?.thumbnails.removeAll { $0 === finished }
                }
                thumbnails.append(thumbnail)
                thumbnail.show()
                return
            }
            if defaults.bool(forKey: DefaultsKey.recorderOpenEditor), openEditor(with: take) {
                link?.withdraw()
                return
            }
            saveAsRecorded(take, export: nil, reveal: false, link: link) {}
            return
        }
        saveDirect(take, reason: reason, link: link)
    }

    /// Saves the recording as it was recorded, pointer included, into the
    /// chosen folder under its dated name, copies the file and reports where
    /// it went. An export that fails keeps the recording in the editor rather
    /// than losing it.
    func saveAsRecorded(_ take: RecorderTakeStore.Take,
                        export existing: RecorderQuickExport?,
                        reveal: Bool,
                        alwaysCopies: Bool = false,
                        link: CaptureClipboardLink? = nil,
                        completion: @escaping () -> Void) {
        guard let export = existing ?? RecorderQuickExport(take: take, strings: strings,
                                                           link: link) else {
            saveDirect(take, reason: nil, link: link)
            completion()
            return
        }
        savingExports[take.id] = export
        export.start()
        export.whenDone { [weak self] url in
            guard let self else { return }
            // Already saved while the app was quitting.
            guard self.savingExports.removeValue(forKey: take.id) != nil else { return }
            defer { completion() }
            guard url != nil, let destination = self.place(export, keepingOriginal: false) else {
                export.removeFile()
                NSSound.beep()
                QuickToolHUD.show(icon: "record.circle", message: self.strings.exportFailed)
                if !self.openEditor(with: take) {
                    self.saveDirect(take, reason: nil, link: export.handOverLink())
                }
                return
            }
            export.removeFile()
            RecorderTakeStore.shared.delete(take)
            self.announceSaved(destination, reason: nil, alwaysCopies: alwaysCopies,
                               link: export.link)
            if reveal { NSWorkspace.shared.activateFileViewerSelecting([destination]) }
        }
        sweepTakes()
    }

    /// Puts an export's finished file in the folder, whole in one step, and
    /// says where: the place the clipboard's link named when there is one,
    /// so the link is good the moment the file is there. Only when that
    /// place cannot take it, because the folder has gone or something else
    /// turned up under the name, does the file get a new name. Nil when it
    /// could not be put anywhere.
    private func place(_ export: RecorderQuickExport, keepingOriginal: Bool) -> URL? {
        guard export.state == .finished else { return nil }
        if let named = export.link?.destination,
           (try? RecorderSupport.land(export.fileURL, at: named, keepingOriginal: keepingOriginal)) != nil {
            return named
        }
        let fresh = Self.saveDestination(strings: strings, fileExtension: "mp4")
        guard (try? RecorderSupport.land(export.fileURL, at: fresh, keepingOriginal: keepingOriginal)) != nil
        else { return nil }
        return fresh
    }

    /// A recording saved while its thumbnail was still in the corner: where
    /// it went, and the clipboard's change count right after its file was put
    /// there, when it was.
    struct SavedWhileShown {
        let url: URL
        let clipboardChange: Int?
    }

    /// Saves a recording whose export has just finished and whose thumbnail
    /// is still up, so its file is on the clipboard without waiting for the
    /// thumbnail to leave. The take and the export stay with the thumbnail,
    /// which can still be dragged, opened in the editor or thrown away. Nil
    /// when the file could not be put in the folder: the thumbnail then
    /// saves the usual way, and that is where a failure is reported.
    func saveWhileShown(_ export: RecorderQuickExport) -> SavedWhileShown? {
        // Copied rather than moved: a drag hands over the private file, and
        // may already have promised it. On the same volume the copy is a
        // clone and takes neither time nor room.
        guard let destination = place(export, keepingOriginal: true) else { return nil }
        let copied = announceSaved(destination, reason: nil, link: export.link)
        return SavedWhileShown(url: destination,
                               clipboardChange: copied ? NSPasteboard.general.changeCount : nil)
    }

    /// The thumbnail of a recording already saved has gone. Only the take
    /// and the private file behind it are left to clear away.
    func finishSaved(_ saved: SavedWhileShown, take: RecorderTakeStore.Take,
                     export: RecorderQuickExport, reveal: Bool = false, copies: Bool = false) {
        export.removeFile()
        RecorderTakeStore.shared.delete(take)
        if copies, CaptureClipboard.copyFile(saved.url) {
            let format = FeatureStrings.screenshot(L10n.shared.language).savedAndCopiedHUDFormat
            QuickToolHUD.show(icon: "record.circle",
                              message: String(format: format,
                                              saved.url.deletingLastPathComponent().lastPathComponent))
        }
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([saved.url]) }
    }

    /// A recording already saved is thrown away after all: its file goes,
    /// and comes off the clipboard too unless something else was copied
    /// since, so nothing is left there that can no longer be pasted.
    func discardSaved(_ saved: SavedWhileShown, take: RecorderTakeStore.Take,
                      export: RecorderQuickExport) {
        try? FileManager.default.removeItem(at: saved.url)
        if let link = export.link {
            link.withdraw()
        } else if let change = saved.clipboardChange {
            CaptureClipboard.withdraw(changeCount: change)
        }
        export.removeFile()
        RecorderTakeStore.shared.delete(take)
        RecentCaptureService.shared.reload()
    }

    /// The app is quitting: whatever can be kept is kept now, without
    /// waiting on an export. A clipboard still linked to the recording is
    /// pointed at the file that was kept, or cleared of a link to none.
    func saveSynchronously(_ take: RecorderTakeStore.Take, export: RecorderQuickExport) {
        if let destination = place(export, keepingOriginal: false) {
            RecorderTakeStore.shared.delete(take)
            export.link?.confirm(destination)
            return
        }
        export.cancel()
        let destination = Self.saveDestination(strings: strings, fileExtension: "mov")
        if (try? RecorderTakeStore.shared.saveDirectly(take, to: destination)) != nil {
            export.link?.confirm(destination)
        } else {
            export.link?.withdraw()
        }
    }

    /// Saves the take as it was captured. A link that already names a file
    /// of the take's kind gets it there; any other is pointed at where the
    /// file went.
    private func saveDirect(_ take: RecorderTakeStore.Take, reason: String?,
                            link: CaptureClipboardLink? = nil) {
        let kind = take.videoURL.pathExtension
        var destination = Self.saveDestination(strings: strings, fileExtension: kind)
        if let named = link?.destination, named.pathExtension == kind,
           !FileManager.default.fileExists(atPath: named.path) {
            destination = named
        }
        do {
            try RecorderTakeStore.shared.saveDirectly(take, to: destination)
        } catch {
            NSSound.beep()
            QuickToolHUD.show(icon: "record.circle", message: strings.recordFailed)
            link?.withdraw()
            openEditor(with: take)
            return
        }
        announceSaved(destination, reason: reason, link: link)
    }

    func saveAudio(_ take: RecorderTakeStore.Take, reason: String? = nil) {
        let destination = Self.saveDestination(strings: strings, fileExtension: take.videoURL.pathExtension)
        updateAudioFile({
            try await RecorderTakeStore.shared.saveAudio(take, to: destination)
        }) { [weak self] saved in
            guard let self else { return }
            if saved {
                self.announceSaved(destination, reason: reason, audioOnly: true)
            } else {
                NSSound.beep()
                QuickToolHUD.show(icon: "waveform", message: self.strings.audioSaveFailedHUD,
                                  showsFullMessage: true)
            }
        }
    }

    func discardAudio(_ take: RecorderTakeStore.Take) {
        updateAudioFile({
            try await RecorderTakeStore.shared.discardAudio(take)
        }) { discarded in
            if !discarded { NSSound.beep() }
        }
    }

    /// A copy, retry or deletion already accepted by the app keeps its
    /// lease until its staged files and private master have been settled.
    private func updateAudioFile(_ work: @escaping () async throws -> Void,
                                 completion: @escaping (Bool) -> Void) {
        guard !isTerminating else { return }
        pendingAudioWork.enter()
        Task.detached(priority: .utility) { [weak self, pendingAudioWork] in
            let succeeded: Bool
            do {
                try await work()
                succeeded = true
            } catch {
                succeeded = false
            }
            RecorderWriter.onMainRunLoop {
                defer { pendingAudioWork.leave() }
                guard let self, !self.isTerminating else { return }
                completion(succeeded)
                self.refreshRecoverableAudio()
            }
        }
    }

    func refreshRecoverableAudio() {
        recoveryRefresh &+= 1
        let refresh = recoveryRefresh
        Task { @MainActor [weak self] in
            let takes = await Task.detached(priority: .utility) {
                await RecorderTakeStore.shared.recoverableAudioTakes()
            }.value
            guard let self, refresh == self.recoveryRefresh else { return }
            self.recoverableAudio = takes
        }
    }

    /// Every saved recording lands in the recent captures and, unless that
    /// was turned off, on the clipboard as a file. A recording the
    /// clipboard has had a link to since it stopped is there already and is
    /// not copied again, which leaves alone whatever has been copied since.
    /// Asked for by name, the copy is made either way.
    @discardableResult
    private func announceSaved(_ destination: URL, reason: String?, audioOnly: Bool = false,
                               alwaysCopies: Bool = false,
                               link: CaptureClipboardLink? = nil) -> Bool {
        RecentCaptureService.shared.recordRecording(at: destination, audioOnly: audioOnly)
        let copied: Bool
        if let link {
            copied = link.confirm(destination) || (alwaysCopies && CaptureClipboard.copyFile(destination))
            if let stopPressedAt {
                Self.log.info("Linked recording's file in place \(CACurrentMediaTime() - stopPressedAt, format: .fixed(precision: 3)) s after Stop")
            }
        } else {
            copied = alwaysCopies
                ? CaptureClipboard.copyFile(destination)
                : CaptureClipboard.copyIfWanted(destination)
        }
        let folder = destination.deletingLastPathComponent().lastPathComponent
        let format = copied
            ? FeatureStrings.screenshot(L10n.shared.language).savedAndCopiedHUDFormat
            : strings.savedHUDFormat
        QuickToolHUD.show(icon: "record.circle", message: reason ?? String(format: format, folder))
        return copied
    }

    /// The configured folder when it still exists, otherwise the Desktop, with
    /// a unique dated name. Deliberately the same shape the screenshot tool
    /// uses, so both tools behave the same way about where things land.
    static func saveDestination(strings: RecorderFeatureStrings,
                                fileExtension: String) -> URL {
        let manager = FileManager.default
        var folder: URL?
        let stored = UserDefaults.standard.string(forKey: DefaultsKey.recorderSaveFolder) ?? ""
        if RecorderSupport.isClipboardOnly(stored) { RecorderSupport.prepareClipboardOnlyFolder() }
        if !stored.isEmpty {
            let expanded = (stored as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if manager.fileExists(atPath: expanded, isDirectory: &isDirectory),
               isDirectory.boolValue {
                folder = URL(fileURLWithPath: expanded)
            }
        }
        let destination = folder
            ?? manager.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? manager.homeDirectoryForCurrentUser
        let name = RecorderSupport.recordingFileName(prefix: strings.fileNamePrefix,
                                                     date: Date(),
                                                     uses12HourClock: RecorderSupport.systemUses12HourClock,
                                                     fileExtension: fileExtension)
        // A name the clipboard already links to is taken too, though its
        // file has yet to arrive.
        let unique = ScreenshotSupport.uniqueFileName(name) { candidate in
            let url = destination.appendingPathComponent(candidate)
            return manager.fileExists(atPath: url.path) || CaptureClipboardLink.isSpokenFor(url)
        }
        return destination.appendingPathComponent(unique)
    }

    // MARK: - Failures

    private func report(_ failure: RecorderFailure) {
        switch failure {
        case .permissionDenied:
            Permissions.shared.requestScreenRecording()
        case .microphoneUnavailable:
            QuickToolHUD.show(icon: "mic.slash", message: strings.microphoneUnavailableHUD)
        case .noMedia:
            QuickToolHUD.show(icon: "waveform", message: strings.audioNoMedia)
        case .audioDeviceChanged:
            QuickToolHUD.show(icon: "speaker.wave.2", message: strings.audioDeviceChangedHUD)
        case .diskFull:
            reportNoSpace()
        case .noContent, .streamFailed, .writerFailed:
            QuickToolHUD.show(icon: "record.circle", message: strings.recordFailed)
        }
    }

    private func reportNoSpace() {
        let alert = NSAlert()
        alert.messageText = strings.noSpaceTitle
        alert.informativeText = strings.noSpaceMessage
        alert.alertStyle = .warning
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Retention

    private func sweepTakes() {
        // Read on the main thread, where the editors live, and handed over as
        // a value: a recording with a window on screen is never swept.
        var owned = Set(editors.map(\.takeID))
        if let session { owned.insert(session.take.id) }
        owned.formUnion(thumbnails.map(\.take.id))
        owned.formUnion(savingExports.keys)
        let keep = owned
        Task.detached(priority: .utility) {
            await RecorderTakeStore.shared.sweep(keeping: keep)
        }
    }
}
