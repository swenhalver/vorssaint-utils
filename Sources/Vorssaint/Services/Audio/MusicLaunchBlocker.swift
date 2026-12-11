// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreServices

/// Blocks a new system music-app process only when a trusted media-key
/// observation, or the system's logged request to open it for a media
/// command (headphones, AirPods, Control Center), explains it. Other launches
/// are preserved, including voice, automation and login. Nothing runs while
/// the option, feature or required permission is off.
final class MusicLaunchBlocker: ObservableObject {
    static let shared = MusicLaunchBlocker()

    /// The current and the legacy identifier of the system music app.
    static let blockedBundleIDs: Set<String> = ["com.apple.Music", "com.apple.iTunes"]

    @Published private(set) var isMonitoring = false

    private var observers: [NSObjectProtocol] = []
    private var mediaKeyTap: CFMachPort?
    private var mediaKeyTapSource: CFRunLoopSource?
    /// One media key press produces both a will-launch and a did-launch
    /// notification; the replacement should open once, not twice.
    private var lastReplacementLaunch: TimeInterval = 0
    private var lastMediaKeyAt: TimeInterval?
    /// Only Play/Pause asks the replacement to play; the other keys open it.
    private var lastMediaKeyCode: UInt16?
    /// The launch already judged at will-launch. Did-launch for the same
    /// process arrives seconds later, once the app is up, by which time the
    /// click that started it is old enough to look like no gesture at all;
    /// judging it again would terminate a launch the user asked for.
    private var judgedLaunchPID: pid_t?
    private let commandWatcher = MediaCommandLaunchWatcher()
    /// A media-command launch request the log reported before its launch.
    private var commandRequest: (bundleID: String, at: TimeInterval, plays: Bool)?
    /// A launch no key explained, kept briefly in case its request is logged late.
    private var unexplainedLaunch: (app: NSRunningApplication, at: TimeInterval)?
    /// The launch a media key just blocked. The system logs that launch's
    /// request afterwards, and that one line must not arm another block.
    private var lastBlockAt: TimeInterval?
    /// When the last launch was blocked, kept so a log readback never takes
    /// an older press as the reason for a newer launch.
    private var lastBlockedLaunchAt: TimeInterval?
    /// Logged requests already used to block or already set aside, by time.
    private var consumedRequests: [TimeInterval] = []

    private init() {}

    func syncWithPreferences() {
        if isEnabled, AXIsProcessTrusted() {
            start()
        } else {
            stop()
        }
    }

    private var isEnabled: Bool {
        AppFeature.musicBlock.isAvailable && UserDefaults.standard.bool(forKey: DefaultsKey.musicBlockEnabled)
    }

    private func start() {
        installMediaKeyTap()
        guard let mediaKeyTap, CGEvent.tapIsEnabled(tap: mediaKeyTap) else {
            stop()
            return
        }
        isMonitoring = true
        startCommandWatcher()
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        // Will-launch usually wins the race before any window shows;
        // did-launch catches the rare launch that slips past it.
        observers = [NSWorkspace.willLaunchApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                self?.handleLaunch(note)
            }
        }
    }

    func stop() {
        isMonitoring = false
        removeMediaKeyTap()
        stopCommandWatcher()
        lastMediaKeyAt = nil
        judgedLaunchPID = nil
        guard !observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for observer in observers { center.removeObserver(observer) }
        observers = []
    }

    private func handleLaunch(_ note: Notification) {
        guard isEnabled, AXIsProcessTrusted(), !observers.isEmpty else {
            stop()
            return
        }
        guard let mediaKeyTap, CGEvent.tapIsEnabled(tap: mediaKeyTap) else {
            lastMediaKeyAt = nil
            isMonitoring = false
            return
        }
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let bundleID = app.bundleIdentifier,
              Self.blockedBundleIDs.contains(bundleID),
              app.processIdentifier != judgedLaunchPID else { return }
        judgedLaunchPID = app.processIdentifier
        // One observed key may explain one launch, never a second app process
        // or a relaunch requested while that key is still recent.
        let trigger = lastMediaKeyAt
        lastMediaKeyAt = nil
        guard MusicLaunchSupport.shouldBlockLaunch(
            now: ProcessInfo.processInfo.systemUptime,
            lastTriggerAt: trigger,
            secondsSinceUserGesture: Self.secondsSinceUserGesture
        ) else {
            awaitMediaCommand(for: app)
            return
        }
        block(app, startingPlayback: lastMediaKeyCode == MusicLaunchSupport.playPauseKeyCode)
    }

    private func block(_ app: NSRunningApplication, startingPlayback: Bool) {
        lastBlockAt = ProcessInfo.processInfo.systemUptime
        lastBlockedLaunchAt = lastBlockAt
        guard app.forceTerminate() || app.terminate() else { return }
        openReplacementIfConfigured(startingPlayback: startingPlayback
            && UserDefaults.standard.bool(forKey: DefaultsKey.musicBlockPlayReplacement))
    }

    private func startCommandWatcher() {
        commandWatcher.start { [weak self] request in
            self?.handleCommandRequest(bundleID: request.bundleID, plays: request.plays,
                                       loggedAt: request.loggedAt)
        }
    }

    private func stopCommandWatcher() {
        commandWatcher.stop()
        commandRequest = nil
        unexplainedLaunch = nil
        lastBlockAt = nil
        lastBlockedLaunchAt = nil
        consumedRequests = []
    }

    /// No key explained this launch; a media-command request logged just
    /// before it does, and one logged just after it still can.
    private func awaitMediaCommand(for app: NSRunningApplication) {
        let now = ProcessInfo.processInfo.systemUptime
        if let request = commandRequest, request.bundleID == app.bundleIdentifier,
           MusicLaunchSupport.isCommandLaunch(launchAt: now, requestAt: request.at) {
            commandRequest = nil
            blockForCommand(app, startingPlayback: request.plays)
            return
        }
        unexplainedLaunch = (app, now)
        lookUpLoggedCommand(for: app, launchedAt: now)
    }

    /// The stream can miss a request: a stream past its timeout ends on the
    /// line instead of printing it, and a stream is briefly down when it is
    /// replaced. The log itself still has the line, so it is read back.
    private func lookUpLoggedCommand(for app: NSRunningApplication, launchedAt: TimeInterval) {
        let pid = app.processIdentifier
        DispatchQueue.main.asyncAfter(deadline: .now() + MusicLaunchSupport.commandLookupDelay) { [weak self] in
            guard let self, self.unexplainedLaunch?.app.processIdentifier == pid else { return }
            self.commandWatcher.lookUpRecent { [weak self] requests in
                guard let self, let pending = self.unexplainedLaunch,
                      pending.app.processIdentifier == pid, !pending.app.isTerminated,
                      self.isEnabled, AXIsProcessTrusted(), !self.observers.isEmpty,
                      let bundleID = pending.app.bundleIdentifier,
                      let request = MusicLaunchSupport.loggedRequest(
                        requests, bundleID: bundleID, launchAt: launchedAt,
                        after: self.lastBlockedLaunchAt, consumed: self.consumedRequests)
                else { return }
                self.unexplainedLaunch = nil
                self.consume(request.loggedAt)
                self.blockForCommand(pending.app, startingPlayback: request.plays)
            }
        }
    }

    private func consume(_ loggedAt: TimeInterval?) {
        guard let loggedAt else { return }
        consumedRequests.append(loggedAt)
        if consumedRequests.count > 8 { consumedRequests.removeFirst() }
    }

    /// The request that explains this launch has been read already, so no
    /// line is still to come for it. Keeping the block's time would drop
    /// the request of the next press, and that press would open the app.
    private func blockForCommand(_ app: NSRunningApplication, startingPlayback: Bool) {
        block(app, startingPlayback: startingPlayback)
        lastBlockAt = nil
    }

    private func handleCommandRequest(bundleID: String, plays: Bool, loggedAt: TimeInterval? = nil) {
        guard Self.blockedBundleIDs.contains(bundleID), isEnabled, AXIsProcessTrusted(),
              !observers.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // A readback already blocked the launch this request explains.
        if let loggedAt, consumedRequests.contains(where: {
            abs($0 - loggedAt) <= MusicLaunchSupport.sameRequestTolerance
        }) { return }
        // Whatever this request is used for below, a readback must not use it again.
        consume(loggedAt)
        if let pending = unexplainedLaunch, pending.app.bundleIdentifier == bundleID {
            unexplainedLaunch = nil
            if !pending.app.isTerminated,
               MusicLaunchSupport.isCommandLaunch(launchAt: pending.at, requestAt: now) {
                blockForCommand(pending.app, startingPlayback: plays)
                return
            }
        }
        // A media key already blocked this launch; its request arrives after,
        // once. Any later request belongs to a new press.
        if let blockedAt = lastBlockAt {
            lastBlockAt = nil
            if MusicLaunchSupport.isCommandLaunch(launchAt: blockedAt, requestAt: now) { return }
        }
        commandRequest = (bundleID, now, plays)
    }

    /// Pointer buttons and ordinary keys can ask to open an app. Modifier
    /// keys are excluded because holding fn may be how a media key is sent.
    private static let userGestureEventTypes: [CGEventType] = [
        .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
        .otherMouseDown, .otherMouseUp, .keyDown,
    ]

    /// Read from the session's event state, which needs no tap and no
    /// permission.
    private static var secondsSinceUserGesture: TimeInterval {
        userGestureEventTypes.map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        }.min() ?? .infinity
    }

    private func openReplacementIfConfigured(startingPlayback: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastReplacementLaunch > 1.0 else { return }
        lastReplacementLaunch = now

        let path = UserDefaults.standard.string(forKey: DefaultsKey.musicBlockReplacementPath) ?? ""
        guard !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        // The replacement must never be the app being blocked, or the two
        // settings would chase each other in a launch-and-kill loop.
        guard let replacementID = Bundle(url: url)?.bundleIdentifier,
              !Self.blockedBundleIDs.contains(replacementID),
              FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { app, _ in
            // Play/Pause asked for music, not just a window.
            guard startingPlayback, self.isEnabled,
                  UserDefaults.standard.bool(forKey: DefaultsKey.musicBlockPlayReplacement),
                  let app else { return }
            MusicReplacementPlayback.start(app)
        }
    }

    private func installMediaKeyTap() {
        guard mediaKeyTap == nil else { return }
        let systemDefined = CGEventType(rawValue: MusicLaunchSupport.systemDefinedEventTypeRawValue)!
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let blocker = Unmanaged<MusicLaunchBlocker>.fromOpaque(userInfo).takeUnretainedValue()
            return blocker.handleMediaKeyEvent(type: type, event: event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(1 << systemDefined.rawValue),
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }
        mediaKeyTap = tap
        mediaKeyTapSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func removeMediaKeyTap() {
        guard let tap = mediaKeyTap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let mediaKeyTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), mediaKeyTapSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        mediaKeyTapSource = nil
        mediaKeyTap = nil
    }

    private func handleMediaKeyEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard isEnabled, AXIsProcessTrusted(), let mediaKeyTap else {
            stop()
            return Unmanaged.passUnretained(event)
        }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // A gap in observation invalidates the pending launch decision.
            lastMediaKeyAt = nil
            CGEvent.tapEnable(tap: mediaKeyTap, enable: true)
            isMonitoring = CGEvent.tapIsEnabled(tap: mediaKeyTap)
            return Unmanaged.passUnretained(event)
        }
        guard CGEvent.tapIsEnabled(tap: mediaKeyTap) else {
            lastMediaKeyAt = nil
            isMonitoring = false
            return Unmanaged.passUnretained(event)
        }
        guard type.rawValue == MusicLaunchSupport.systemDefinedEventTypeRawValue,
              let nsEvent = NSEvent(cgEvent: event),
              MusicLaunchSupport.isMusicLaunchTrigger(subtype: Int(nsEvent.subtype.rawValue),
                                                      data1: nsEvent.data1)
        else { return Unmanaged.passUnretained(event) }
        // A key sent to an existing player cannot explain a later new launch.
        // A race with startup errs on the side of leaving the app alone.
        guard !Self.blockedBundleIDs.contains(where: {
            !NSRunningApplication.runningApplications(withBundleIdentifier: $0).isEmpty
        }) else {
            lastMediaKeyAt = nil
            return Unmanaged.passUnretained(event)
        }
        // Use the event's time, not delivery time: a delayed callback must
        // not turn an old key press into fresh launch evidence.
        lastMediaKeyAt = nsEvent.timestamp
        lastMediaKeyCode = MusicLaunchSupport.keyCode(data1: nsEvent.data1)
        return Unmanaged.passUnretained(event)
    }
}

/// Starts playback in the app opened in place of the music app. The command
/// comes from that app's own scripting dictionary, so an app that declares
/// none is only opened, as before, and the media key is never replayed.
private enum MusicReplacementPlayback {
    private static let queue = DispatchQueue(label: "com.vorssaint.music-block.playback",
                                             qos: .userInitiated)

    static func start(_ app: NSRunningApplication) {
        guard let url = app.bundleURL,
              let command = NotchMusicAutomationCapabilities.load(bundleURL: url)?.playCommand else { return }
        let launching = !app.isFinishedLaunching
        let deadline = ProcessInfo.processInfo.systemUptime + MusicLaunchSupport.replacementLaunchTimeout
        queue.async { waitForLaunch(app, command: command, launching: launching, deadline: deadline) }
    }

    private static func waitForLaunch(_ app: NSRunningApplication,
                                      command: NotchMusicAutomationCapabilities.Event,
                                      launching: Bool, deadline: TimeInterval) {
        guard !app.isTerminated, ProcessInfo.processInfo.systemUptime < deadline else { return }
        guard app.isFinishedLaunching else {
            queue.asyncAfter(deadline: .now() + 0.1) {
                waitForLaunch(app, command: command, launching: launching, deadline: deadline)
            }
            return
        }
        // A player that just started may not take commands the moment it is up.
        let settle = launching ? MusicLaunchSupport.replacementSettleDelay : 0
        queue.asyncAfter(deadline: .now() + settle) {
            send(command, to: app, attemptsLeft: MusicLaunchSupport.playbackAttempts)
        }
    }

    private static func send(_ command: NotchMusicAutomationCapabilities.Event,
                             to app: NSRunningApplication, attemptsLeft: Int) {
        guard !app.isTerminated else { return }
        let target = NSAppleEventDescriptor(processIdentifier: app.processIdentifier)
        // Consent is asked once per app, right after the key that needs it;
        // a refusal leaves the app opened, as before.
        var status = Int(AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, true))
        if status == Int(noErr) {
            let event = NSAppleEventDescriptor(eventClass: command.eventClass, eventID: command.eventID,
                                               targetDescriptor: target,
                                               returnID: AEReturnID(kAutoGenerateReturnID),
                                               transactionID: AETransactionID(kAnyTransactionID))
            do {
                _ = try event.sendEvent(options: [.waitForReply, .neverInteract, .dontRecord], timeout: 2)
                return
            } catch {
                status = (error as NSError).code
            }
        }
        guard attemptsLeft > 1, MusicLaunchSupport.playbackNeverArrived(status) else { return }
        queue.asyncAfter(deadline: .now() + 0.5) {
            send(command, to: app, attemptsLeft: attemptsLeft - 1)
        }
    }
}
