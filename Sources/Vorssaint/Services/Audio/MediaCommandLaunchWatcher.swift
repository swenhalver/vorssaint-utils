// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Foundation

/// Reports when the system opens an app for a media command. Headphones,
/// AirPods and Control Center send Play through mediaremoted without any
/// key event this process could observe; only the system log records that
/// mediaremoted asked for the launch. Reading the log needs an admin
/// account; without one the stream ends at once and nothing is reported.
final class MediaCommandLaunchWatcher {
    typealias Handler = (MusicLaunchSupport.CommandRequest) -> Void

    private var process: Process?
    /// Streams being replaced. Each stays open a moment after its successor
    /// starts, so no line falls between the two.
    private var retiring: [Process] = []
    private var handler: Handler?
    private var restartWork: DispatchWorkItem?
    private var rotateWork: DispatchWorkItem?
    private var quickExits = 0
    private var startedAt: TimeInterval = 0
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// Lines both streams of an overlap reported; each request counts once.
    private var recentLines: [String] = []

    /// Each stream ends on its own after this long, so a stream orphaned by
    /// a crash cannot outlive the app for long.
    private static let streamTimeout = "10m"
    /// A stream is replaced well before its timeout. `log` ends a stream
    /// that is past its timeout when the next matching line wakes it, and
    /// that line is never printed: the press it records then opens Music.
    private static let rotateAfter: TimeInterval = 8 * 60
    private static let overlap: TimeInterval = 2
    private static let lookupQueue = DispatchQueue(label: "com.vorssaint.music-block.log-lookup",
                                                   qos: .userInitiated)

    var isRunning: Bool { process != nil }

    func start(_ handler: @escaping Handler) {
        self.handler = handler
        if observers.isEmpty {
            let app = NotificationCenter.default
            let workspace = NSWorkspace.shared.notificationCenter
            observers = [
                (app, app.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                      queue: .main) { [weak self] _ in self?.stop() }),
                // A stream's timeout keeps running through sleep; the first
                // press after waking must not land on a stream about to end.
                (workspace, workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                  queue: .main) { [weak self] _ in self?.rotate() }),
            ]
        }
        guard process == nil, restartWork == nil else { return }
        quickExits = 0
        launch()
    }

    func stop() {
        handler = nil
        restartWork?.cancel()
        restartWork = nil
        rotateWork?.cancel()
        rotateWork = nil
        recentLines.removeAll()
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        let running = retiring + [process].compactMap { $0 }
        process = nil
        retiring = []
        for task in running { end(task) }
    }

    /// Reads the last few seconds of the log for launch requests, for a
    /// launch the stream did not explain. Calls back on the main queue.
    func lookUpRecent(_ completion: @escaping ([MusicLaunchSupport.CommandRequest]) -> Void) {
        Self.lookupQueue.async {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
            task.arguments = ["show", "--style", "compact", "--last", MusicLaunchSupport.commandLookupSpan,
                              "--predicate", MusicLaunchSupport.commandLaunchLogPredicate]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            var requests: [MusicLaunchSupport.CommandRequest] = []
            if (try? task.run()) != nil {
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                task.waitUntilExit()
                let now = Date(), uptime = ProcessInfo.processInfo.systemUptime
                requests = String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap {
                    MusicLaunchSupport.commandRequest(in: String($0), now: now, uptime: uptime)
                }
            }
            DispatchQueue.main.async { completion(requests) }
        }
    }

    private func launch() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        task.arguments = ["stream", "--style", "compact", "--timeout", Self.streamTimeout,
                          "--predicate", MusicLaunchSupport.commandLaunchLogPredicate]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        // Each stream keeps its own partial line; an overlapping stream's
        // bytes must never be joined to it.
        var buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async {
                guard let self else { return }
                buffer.append(data)
                self.receive(&buffer)
            }
        }
        task.terminationHandler = { [weak self] ended in
            DispatchQueue.main.async { self?.streamEnded(ended) }
        }
        do {
            try task.run()
            process = task
            startedAt = ProcessInfo.processInfo.systemUptime
            scheduleRotation()
        } catch {
            process = nil
        }
    }

    /// Lines are read until the stream's pipe closes, even after the stream
    /// ended or was replaced: the last line before a stream ends is still a
    /// press.
    private func receive(_ buffer: inout Data) {
        guard handler != nil else { buffer.removeAll(); return }
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = String(decoding: buffer[buffer.startIndex..<newline], as: UTF8.self)
            buffer.removeSubrange(buffer.startIndex...newline)
            guard !recentLines.contains(line),
                  let request = MusicLaunchSupport.commandRequest(
                    in: line, now: Date(), uptime: ProcessInfo.processInfo.systemUptime)
            else { continue }
            recentLines.append(line)
            if recentLines.count > 16 { recentLines.removeFirst() }
            handler?(request)
        }
        // A runaway line without a newline must not grow without bound.
        if buffer.count > 64 * 1024 { buffer.removeAll() }
    }

    /// The wall clock is used so a rotation that came due during sleep
    /// happens on waking.
    private func scheduleRotation() {
        rotateWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.rotate() }
        rotateWork = work
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + Self.rotateAfter, execute: work)
    }

    /// Starts a fresh stream, then closes the old one once the two overlap.
    private func rotate() {
        guard handler != nil, let old = process else { return }
        rotateWork?.cancel()
        rotateWork = nil
        process = nil
        retiring.append(old)
        launch()
        guard process != nil else {
            // No fresh stream; keep the old one rather than none.
            retiring.removeAll { $0 === old }
            process = old
            scheduleRotation()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.overlap) { [weak self] in
            guard let self, self.retiring.contains(where: { $0 === old }) else { return }
            self.retiring.removeAll { $0 === old }
            self.end(old)
        }
    }

    private func end(_ task: Process) {
        if task.isRunning { task.terminate() }
    }

    /// A stream that ends before its rotation is started again at once. A
    /// stream that keeps ending right away (no admin rights) is given up.
    private func streamEnded(_ ended: Process) {
        retiring.removeAll { $0 === ended }
        guard ended === process else { return }
        process = nil
        rotateWork?.cancel()
        rotateWork = nil
        guard handler != nil else { return }
        let ranFor = ProcessInfo.processInfo.systemUptime - startedAt
        quickExits = ranFor < 5 ? quickExits + 1 : 0
        guard quickExits < 3 else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.restartWork = nil
            guard self.handler != nil, self.process == nil else { return }
            self.launch()
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (quickExits == 0 ? 0.2 : 5), execute: work)
    }
}
