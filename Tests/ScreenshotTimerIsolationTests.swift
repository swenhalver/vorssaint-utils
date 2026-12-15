// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// The screenshot timer's countdown is an AppKit panel. The selection
/// controller awaits it from a main-actor task, and an unisolated async
/// method would run on the cooperative pool instead, where making the panel
/// raised and crashed the app. Runs the real `countDown`.
final class ScreenshotTimerIsolationTests {
    enum QuickToolHUD {
        static var shown: [Int] = []
        static var ends = 0
        static var offMain = 0
        static var cancelAt: Int?
        static func showCountdown(_ value: Int, for tool: ScreenCaptureTool, onCancel: @escaping () -> Void) {
            if !Thread.isMainThread { offMain += 1 }
            shown.append(value)
            if value == cancelAt { onCancel() }
        }
        static func endCountdown(for tool: ScreenCaptureTool) {
            if !Thread.isMainThread { offMain += 1 }
            ends += 1
        }
        static func reset(cancelAt: Int?) {
            shown = []; ends = 0; offMain = 0; self.cancelAt = cancelAt
        }
    }
    final class Box { var result: Bool? }

    var finished = false
    func cancel() { finished = true }

    private static func countDown(_ seconds: Int) -> Bool? {
        let subject = ScreenshotTimerIsolationTests(), box = Box()
        Task { @MainActor in box.result = await subject.countDown(seconds) }
        let deadline = Date().addingTimeInterval(5)
        while box.result == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        return box.result
    }

    static func run(_ suite: TestSuite) {
        QuickToolHUD.reset(cancelAt: nil)
        let completed = countDown(3)
        suite.expect(QuickToolHUD.offMain == 0,
                     "the screenshot timer shows and closes its countdown on the main thread")
        suite.expect(completed == true && QuickToolHUD.shown == [3, 2, 1] && QuickToolHUD.ends == 1,
                     "the screenshot timer counts down every second, then closes the countdown")

        QuickToolHUD.reset(cancelAt: 2)
        let cancelled = countDown(3)
        suite.expect(cancelled == false && QuickToolHUD.shown == [3, 2] && QuickToolHUD.ends == 1
                        && QuickToolHUD.offMain == 0,
                     "clicking the screenshot timer's countdown cancels the capture and closes it")
    }
}
