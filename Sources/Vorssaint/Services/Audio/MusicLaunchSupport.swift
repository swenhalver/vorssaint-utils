// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import Foundation

/// An automatic music-app launch is blocked only on positive evidence: an
/// observed media key, or the system's own record that it opened the app for
/// a media command (headphones, AirPods, Control Center). Absence of a click
/// is not evidence: voice, automation and login can all open an app
/// intentionally without a keyboard or pointer gesture.
enum MusicLaunchSupport {
    static let systemDefinedEventTypeRawValue: UInt32 = 14
    static let auxiliaryControlButtonsSubtype = 8
    static let keyDownState = 10
    /// Launch Services needs a moment after the key to start the app.
    static let launchArmWindow: TimeInterval = 2.0
    static let playPauseKeyCode: UInt16 = 16
    static let nextTrackKeyCode: UInt16 = 17
    static let previousTrackKeyCode: UInt16 = 18
    static let fastForwardKeyCode: UInt16 = 19
    static let rewindKeyCode: UInt16 = 20

    static let musicLaunchKeyCodes: Set<UInt16> = [
        playPauseKeyCode, nextTrackKeyCode, previousTrackKeyCode,
        fastForwardKeyCode, rewindKeyCode
    ]

    /// A player opened in place of the music app gets this long to finish
    /// launching, then this long to settle before it is asked to play.
    static let replacementLaunchTimeout: TimeInterval = 15
    static let replacementSettleDelay: TimeInterval = 1
    static let playbackAttempts = 3

    /// True for the key-down of a media key that would otherwise open the
    /// music app. Releases, auto-repeat and volume or brightness keys do not
    /// count, so those never arm the blocker.
    static func isMusicLaunchTrigger(subtype: Int, data1: Int) -> Bool {
        guard subtype == auxiliaryControlButtonsSubtype else { return false }
        let raw = UInt32(truncatingIfNeeded: data1)
        let state = Int((raw >> 8) & 0xFF)
        guard state == keyDownState, (raw & 0x1) == 0 else { return false }
        return musicLaunchKeyCodes.contains(keyCode(data1: data1))
    }

    static func keyCode(data1: Int) -> UInt16 {
        UInt16((UInt32(truncatingIfNeeded: data1) >> 16) & 0xFFFF)
    }

    /// procNotFound and connectionInvalid: the player was not listening yet,
    /// so the command never arrived and asking again cannot play twice. Any
    /// other failure, a timeout included, may follow delivery.
    static func playbackNeverArrived(_ status: Int) -> Bool {
        status == -600 || status == -609
    }

    /// A newer click or key press takes precedence over a media key. Invalid
    /// or expired evidence always leaves the launch alone. An infinite gesture
    /// age means the session has never seen one, and still needs a real key.
    static func shouldBlockLaunch(now: TimeInterval,
                                  lastTriggerAt: TimeInterval?,
                                  secondsSinceUserGesture: TimeInterval) -> Bool {
        guard now.isFinite, now >= 0, let lastTriggerAt,
              lastTriggerAt.isFinite, lastTriggerAt >= 0,
              !secondsSinceUserGesture.isNaN, secondsSinceUserGesture >= 0 else { return false }
        let elapsed = now - lastTriggerAt
        return (0...launchArmWindow).contains(elapsed) && secondsSinceUserGesture > elapsed
    }

    /// How far apart the system's launch request and the launch itself may
    /// be seen. The log can arrive before or after the launch notification.
    static let commandLaunchWindow: TimeInterval = 3

    /// mediaremoted logs this line when a media command finds no player and
    /// asks Launch Services to open one, e.g.
    /// `Request: MRDLaunchApplicationWithReason<command<Play>=…> for com.apple.Music`.
    static let commandLaunchMarker = "Request: MRDLaunchApplicationWithReason<"
    static let commandLaunchLogPredicate =
        "process == \"mediaremoted\" AND eventMessage CONTAINS \"\(commandLaunchMarker)\""

    /// The app a logged media command asked to open, and whether that
    /// command was a request to play. Nil for any other line.
    static func commandLaunch(in line: String) -> (bundleID: String, plays: Bool)? {
        guard let marker = line.range(of: commandLaunchMarker),
              let target = line.range(of: " for ", options: .backwards, range: marker.upperBound..<line.endIndex)
        else { return nil }
        let bundleID = line[target.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !bundleID.isEmpty, !bundleID.contains(" ") else { return nil }
        let reason = line[marker.upperBound..<target.lowerBound]
        var command = ""
        if let start = reason.range(of: "command<"),
           let end = reason[start.upperBound...].firstIndex(of: ">") {
            command = String(reason[start.upperBound..<end])
        }
        return (bundleID, command == "Play" || command == "TogglePlayPause")
    }

    /// A media-command request read from the log. `loggedAt` is on the
    /// system-uptime clock, nil when the line carried no readable time.
    struct CommandRequest: Equatable {
        let bundleID: String
        let plays: Bool
        let loggedAt: TimeInterval?
    }

    /// How long after an unexplained launch the log is read back for a
    /// request the stream missed, so mediaremoted's line has been stored.
    static let commandLookupDelay: TimeInterval = 0.3
    /// How far back that readback looks.
    static let commandLookupSpan = "8s"
    /// Two readings of one logged line agree to well within this.
    static let sameRequestTolerance: TimeInterval = 0.05

    private static let logTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    /// The wall-clock time a compact-style log line starts with.
    static func logTimestamp(in line: String) -> Date? {
        guard line.count >= 23 else { return nil }
        return logTimestampFormatter.date(from: String(line.prefix(23)))
    }

    /// A logged request with its time moved onto the uptime clock, which the
    /// launch notifications and media keys are timed with.
    static func commandRequest(in line: String, now: Date, uptime: TimeInterval) -> CommandRequest? {
        guard let launch = commandLaunch(in: line) else { return nil }
        let loggedAt = logTimestamp(in: line).map { uptime - now.timeIntervalSince($0) }
        return CommandRequest(bundleID: launch.bundleID, plays: launch.plays, loggedAt: loggedAt)
    }

    /// The request in a log readback that explains a launch the stream did
    /// not: for the same app, close to the launch, newer than the last block
    /// and not one already used, so an earlier press cannot block a later
    /// launch the user asked for.
    static func loggedRequest(_ requests: [CommandRequest], bundleID: String, launchAt: TimeInterval,
                              after lastBlock: TimeInterval?, consumed: [TimeInterval]) -> CommandRequest? {
        requests.filter { request in
            guard request.bundleID == bundleID, let at = request.loggedAt,
                  isCommandLaunch(launchAt: launchAt, requestAt: at) else { return false }
            if let lastBlock, at <= lastBlock { return false }
            return !consumed.contains { abs($0 - at) <= sameRequestTolerance }
        }.min { abs($0.loggedAt! - launchAt) < abs($1.loggedAt! - launchAt) }
    }

    /// A launch and a logged media-command request belong together when
    /// they are seen within the window of each other, in either order.
    static func isCommandLaunch(launchAt: TimeInterval, requestAt: TimeInterval) -> Bool {
        guard launchAt.isFinite, requestAt.isFinite else { return false }
        return abs(launchAt - requestAt) <= commandLaunchWindow
    }
}
