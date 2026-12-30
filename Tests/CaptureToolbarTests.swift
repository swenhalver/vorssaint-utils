// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import CoreGraphics
import Foundation

/// The capture toolbar laid out like the system's own, and what a finished
/// recording turns into: its file name, its look, its thumbnail and where it
/// is saved and copied.
enum CaptureToolbarTests {
    static func run(_ suite: TestSuite) {
        // MARK: File names

        let utc = TimeZone(identifier: "UTC")!
        let evening = Date(timeIntervalSince1970: 1_794_253_863)
        let morning = Date(timeIntervalSince1970: 1_794_207_909)
        let prefix = RecorderFeatureStrings.enUS.fileNamePrefix
        suite.expect(prefix == "Screen Recording",
                     "recordings are named like the system's own, not plain Recording")
        suite.expect(RecorderSupport.recordingFileName(prefix: prefix, date: evening, uses12HourClock: true,
                                                       fileExtension: "mp4", timeZone: utc)
                        == "Screen Recording 2026-11-09 at 7.51.03 PM.mp4"
                     && RecorderSupport.recordingFileName(prefix: prefix, date: morning, uses12HourClock: true,
                                                          fileExtension: "mov", timeZone: utc)
                        == "Screen Recording 2026-11-09 at 7.05.09 AM.mov",
                     "a 12-hour Mac names recordings with the hour as the system does")
        suite.expect(RecorderSupport.recordingFileName(prefix: prefix, date: evening, uses12HourClock: false,
                                                       fileExtension: "mp4", timeZone: utc)
                        == "Screen Recording 2026-11-09 at 19.51.03.mp4",
                     "a 24-hour Mac keeps the 24-hour time in the name")
        suite.expect(RecorderSupport.uses12HourClock(.oneToTwelve)
                     && RecorderSupport.uses12HourClock(.zeroToEleven)
                     && !RecorderSupport.uses12HourClock(.zeroToTwentyThree)
                     && !RecorderSupport.uses12HourClock(.oneToTwentyFour),
                     "the clock follows the hour cycle the Mac reports")
        for language in AppLanguage.allCases {
            let name = FeatureStrings.recorder(language).fileNamePrefix
            suite.expect(!name.isEmpty && !name.contains("/") && !name.contains(":"),
                         "\(language.rawValue): the recording prefix is a valid file name")
        }

        // MARK: A recording saved without the editor

        let plain = RecorderEditDocument.asRecorded(quality: "high", showsClicks: false)
        suite.expect(plain.showsPointer
                     && plain.pointerSmoothing == RecorderMotion.Smoothing.off.rawValue
                     && !plain.zoomEnabled && plain.zoomSegments.isEmpty
                     && plain.backdrop.isEmpty
                     && plain.aspect == RecorderSupport.Aspect.original.rawValue
                     && !plain.showsClickRing
                     && plain.keepsSystemAudio && plain.keepsMicrophone
                     && plain.resolvedQuality == .high,
                     "a recording saved as recorded draws the pointer and adds nothing else")
        suite.expect(RecorderEditDocument.asRecorded(quality: nil, showsClicks: true).showsClickRing
                     && RecorderEditDocument.asRecorded(quality: "nonsense", showsClicks: true)
                        .resolvedQuality == .balanced,
                     "Show mouse clicks rings each click, and an unknown quality reads as balanced")

        // MARK: The floating thumbnail

        let wide = RecorderSupport.thumbnailSize(for: CGSize(width: 3840, height: 2160))
        let tall = RecorderSupport.thumbnailSize(for: CGSize(width: 800, height: 2400))
        suite.expect(wide.width <= 220 && wide.height <= 150 && abs(wide.width / wide.height - 16.0 / 9) < 0.02
                     && tall.height <= 150 && tall.width >= 48,
                     "the thumbnail keeps the recording's shape inside the corner")
        suite.expect(RecorderSupport.thumbnailSize(for: .zero) == CGSize(width: 220, height: 150),
                     "a thumbnail without a picture still has a size")
        suite.expect(!RecorderSupport.thumbnailSwipeSaves(accumulatedFingerTravel: 10)
                     && !RecorderSupport.thumbnailSwipeSaves(accumulatedFingerTravel: -80)
                     && RecorderSupport.thumbnailSwipeSaves(accumulatedFingerTravel: 40),
                     "only a real swipe toward the edge sends the thumbnail away")
        suite.expect(RecorderSupport.floatingThumbnailDuration == 5,
                     "the thumbnail waits as long as the system's before saving")
        suite.expect(RecorderSupport.thumbnailSavesAtOnce(copiesToClipboard: true, thumbnailIsUp: true,
                                                          exported: true),
                     "with copying on, a recording is saved and copied once its file is written, thumbnail or not")
        suite.expect(!RecorderSupport.thumbnailSavesAtOnce(copiesToClipboard: false, thumbnailIsUp: true,
                                                           exported: true),
                     "with copying off, the thumbnail still decides when the recording is saved")
        suite.expect(!RecorderSupport.thumbnailSavesAtOnce(copiesToClipboard: true, thumbnailIsUp: false,
                                                           exported: true)
                     && !RecorderSupport.thumbnailSavesAtOnce(copiesToClipboard: true, thumbnailIsUp: true,
                                                              exported: false),
                     "a thumbnail that has gone, or an export that failed, is left to save the usual way")

        // A private pasteboard: the person's clipboard is neither read nor replaced.
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let recording = FileManager.default.temporaryDirectory
            .appendingPathComponent("Screen Recording \(UUID().uuidString).mp4")
        suite.expect(CaptureClipboard.copyFile(recording, to: clipboard)
                     && (clipboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first?.path == recording.path,
                     "a saved recording goes on the clipboard as its file")
        let copiedAt = clipboard.changeCount
        suite.expect(CaptureClipboard.withdraw(changeCount: copiedAt, from: clipboard)
                     && (clipboard.pasteboardItems ?? []).isEmpty,
                     "a recording thrown away after it was copied comes off the clipboard")
        CaptureClipboard.copyFile(recording, to: clipboard)
        let earlier = clipboard.changeCount
        clipboard.clearContents()
        clipboard.setString("copied since", forType: .string)
        suite.expect(!CaptureClipboard.withdraw(changeCount: earlier, from: clipboard)
                     && clipboard.string(forType: .string) == "copied since",
                     "whatever was copied after the recording stays on the clipboard")

        // MARK: The clipboard's link to a recording still being written

        func linked(copies: Bool = true, recording: Bool = true, audioOnly: Bool = false,
                    cutShort: Bool = false, thumbnail: Bool = true, editor: Bool = false) -> Bool {
            RecorderSupport.copiesLinkOnStop(copiesToClipboard: copies, recording: recording,
                                             audioOnly: audioOnly, cutShort: cutShort,
                                             showsThumbnail: thumbnail, opensEditor: editor)
        }
        suite.expect(linked() && linked(thumbnail: false) && linked(editor: true),
                     "a recording that will be saved and copied goes on the clipboard when it stops")
        suite.expect(!linked(copies: false) && !linked(recording: false) && !linked(audioOnly: true),
                     "nothing is copied with copying off, before a recording started, or for sound alone")
        suite.expect(!linked(thumbnail: false, editor: true)
                     && linked(cutShort: true, thumbnail: false, editor: true),
                     "a recording that opens in the editor is not copied, unless it was cut short and saved as it is")

        func files(on board: NSPasteboard) -> [String] {
            ((board.readObjects(forClasses: [NSURL.self],
                                options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []).map(\.path)
        }
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("vorssaint-link-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let coming = scratch.appendingPathComponent("Screen Recording 2026-12-16 at 01.02.03.mp4")

        do {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let before = Date()
            let link = CaptureClipboardLink(to: coming, on: board)
            let took = Date().timeIntervalSince(before)
            suite.expect(link != nil && took < 0.5 && !FileManager.default.fileExists(atPath: coming.path),
                         "the clipboard takes a link to a file that is not there yet, in no time worth the name")
            if let link {
                let types = (board.types ?? []).map(\.rawValue)
                suite.expect(files(on: board) == [coming.path]
                             && types.contains(NSPasteboard.PasteboardType.fileURL.rawValue)
                             && types.contains("NSFilenamesPboardType")
                             && !ClipboardHistorySensitiveText.isTransient(types),
                             "the link is the plain copied file the finished recording would be")
                suite.expect(link.isOpen && link.holdsClipboard && link.destination == coming
                             && CaptureClipboardLink.isSpokenFor(coming)
                             && !CaptureClipboardLink.isSpokenFor(scratch.appendingPathComponent("Other.mp4")),
                             "the place a link names is spoken for until its file arrives")
                let linkedAt = board.changeCount
                suite.expect(link.confirm(coming) && board.changeCount == linkedAt
                             && files(on: board) == [coming.path] && !link.isOpen
                             && !CaptureClipboardLink.isSpokenFor(coming),
                             "a file saved where the link said leaves the clipboard exactly as it was")
                suite.expect(link.withdraw() && (board.pasteboardItems ?? []).isEmpty,
                             "a recording thrown away after it was saved comes off the clipboard")
            }
        }
        do {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            if let link = CaptureClipboardLink(to: coming, on: board) {
                board.clearContents()
                board.setString("copied since", forType: .string)
                suite.expect(!link.holdsClipboard && !link.confirm(coming)
                             && board.string(forType: .string) == "copied since" && files(on: board).isEmpty,
                             "a file finished after something else was copied leaves that on the clipboard")
                suite.expect(!link.withdraw() && board.string(forType: .string) == "copied since",
                             "and so does throwing the recording away")
            } else {
                suite.expect(false, "a private clipboard takes a link")
            }
        }
        do {
            let board = NSPasteboard.withUniqueName()
            defer { board.releaseGlobally() }
            let elsewhere = scratch.appendingPathComponent("Screen Recording kept as captured.mov")
            if let link = CaptureClipboardLink(to: coming, on: board) {
                suite.expect(link.confirm(elsewhere) && files(on: board) == [elsewhere.path],
                             "a file that had to be saved somewhere else takes the link with it")
            } else {
                suite.expect(false, "a private clipboard takes a link")
            }
            if let link = CaptureClipboardLink(to: coming, on: board) {
                suite.expect(link.withdraw() && (board.pasteboardItems ?? []).isEmpty && !link.isOpen
                             && !CaptureClipboardLink.isSpokenFor(coming),
                             "a link to a recording thrown away or opened in the editor comes off the clipboard")
                suite.expect(link.confirm(elsewhere) && files(on: board) == [elsewhere.path],
                             "a recording saved another way after its export failed is still copied")
            } else {
                suite.expect(false, "a private clipboard takes a link")
            }
            _ = CaptureClipboardLink(to: coming, on: board)
            suite.expect(!CaptureClipboardLink.isSpokenFor(coming),
                         "a link nobody holds any more speaks for nothing")
        }

        // MARK: Putting the finished file in its place

        do {
            let manager = FileManager.default
            let finished = scratch.appendingPathComponent("finished.mp4")
            let contents = Data("a whole recording".utf8)
            try? contents.write(to: finished)
            func hidden() -> [String] {
                ((try? manager.contentsOfDirectory(atPath: scratch.path)) ?? []).filter { $0.hasPrefix(".") }
            }
            let kept = (try? RecorderSupport.land(finished, at: coming, keepingOriginal: true)) != nil
            suite.expect(kept && (try? Data(contentsOf: coming)) == contents
                         && manager.fileExists(atPath: finished.path) && hidden().isEmpty,
                         "a finished recording takes the place its link named, and nothing is left beside it")
            let other = scratch.appendingPathComponent("other.mp4")
            try? Data("something else".utf8).write(to: other)
            let refused = (try? RecorderSupport.land(other, at: coming, keepingOriginal: false)) == nil
            suite.expect(refused && (try? Data(contentsOf: coming)) == contents
                         && manager.fileExists(atPath: other.path) && hidden().isEmpty,
                         "a place something is already at is left alone, and the file stays where it was")
            let missing = scratch.appendingPathComponent("gone", isDirectory: true)
                .appendingPathComponent("Screen Recording.mp4")
            let lost = (try? RecorderSupport.land(other, at: missing, keepingOriginal: false)) == nil
            suite.expect(lost && manager.fileExists(atPath: other.path),
                         "a folder that has gone costs the recording nothing")
            let moved = scratch.appendingPathComponent("Screen Recording moved.mp4")
            let landed = (try? RecorderSupport.land(other, at: moved, keepingOriginal: false)) != nil
            suite.expect(landed && manager.fileExists(atPath: moved.path)
                         && !manager.fileExists(atPath: other.path) && hidden().isEmpty,
                         "a file that is not kept where it came from is moved, not copied")
        }

        // MARK: Save folder choices

        let home = "/Users/someone"
        let desktop = RecorderSupport.saveFolderChoices(stored: "", home: home)
        suite.expect(desktop.map(\.path) == ["/Users/someone/Desktop", "/Users/someone/Documents",
                                              "/Users/someone/Downloads", "/Users/someone/Movies"]
                     && desktop.map(\.isSelected) == [true, false, false, false]
                     && desktop[0].storedValue.isEmpty,
                     "with no folder chosen the Desktop is the one ticked, stored as the default")
        let documents = RecorderSupport.saveFolderChoices(stored: "/Users/someone/Documents/", home: home)
        suite.expect(documents.count == 4 && documents[1].isSelected,
                     "a standard folder is ticked rather than listed twice")
        let custom = RecorderSupport.saveFolderChoices(stored: "/Volumes/Clips", home: home)
        suite.expect(custom.count == 5 && custom[4].isSelected && custom[4].storedValue == "/Volumes/Clips"
                     && !custom[0].isSelected,
                     "a folder picked in Settings stays offered and ticked")

        let added = RecorderSupport.addingSaveLocation("/Volumes/Clips/", to: "", home: home)
        let both = RecorderSupport.addingSaveLocation("/Users/someone/Work", to: added, home: home)
        suite.expect(RecorderSupport.savedLocations(both) == ["/Volumes/Clips", "/Users/someone/Work"]
                     && RecorderSupport.addingSaveLocation("/Volumes/Clips", to: both, home: home) == both
                     && RecorderSupport.addingSaveLocation("/Users/someone/Downloads", to: both, home: home) == both,
                     "a location is added once, and a standard folder is never added")
        let listed = RecorderSupport.saveFolderChoices(
            stored: "/Volumes/Clips", added: RecorderSupport.savedLocations(both), home: home)
        suite.expect(listed.count == 6 && listed.filter(\.isSelected).map(\.path) == ["/Volumes/Clips"],
                     "added locations stay listed and the chosen one is ticked once")
        suite.expect(RecorderSupport.removingSaveLocation("/Volumes/Clips", from: both) == "/Users/someone/Work",
                     "removing a location leaves the others")
        suite.expect(RecorderSupport.saveFolderChoices(stored: "", added: RecorderSupport.savedLocations(both), home: home)
                        .map(\.storedValue) == ["", "/Users/someone/Documents", "/Users/someone/Downloads",
                                                "/Users/someone/Movies", "/Volumes/Clips", "/Users/someone/Work"],
                     "every listed folder stores its own path, the Desktop its default")

        // MARK: Toolbar modes

        suite.expect(CaptureToolbarMode.groups(available: ScreenCaptureTool.allCases)
                        == [[.captureScreen, .captureWindow, .capturePortion, .captureScrolling],
                            [.recordScreen, .recordPortion]],
                     "the toolbar lists capture with scrolling, then record; text is a button beside "
                        + "Markup, QR sits in Options and the color picker has no button")
        let everything = ScreenCaptureTool.allCases
        suite.expect(CaptureToolbarMode.allCases.filter(\.offersMarkup).allSatisfy {
            CaptureToolbarMode.oneClickButtons(in: $0, available: everything) == [.text]
                && CaptureToolbarMode.optionsMenuActions(in: $0, available: everything) == [.qr]
        }, "QR is in the Options menu and not in the toolbar row, which keeps only Text")
        suite.expect(CaptureToolbarMode.optionsMenuActions(in: .capturePortion,
                                                           available: everything.filter { $0 != .qr }).isEmpty
                     && CaptureToolbarMode.optionsMenuActions(in: .captureScrolling, available: everything).isEmpty
                     && CaptureToolbarMode.optionsMenuActions(in: .color, available: everything).isEmpty,
                     "the Options menu offers QR only where the QR button was offered")
        suite.expect(CaptureToolbarMode.oneClickButtons(in: .captureScrolling, available: everything).isEmpty
                     && CaptureToolbarMode.oneClickButtons(in: .capturePortion,
                                                           available: everything.filter { $0 != .text }).isEmpty,
                     "the text button follows the same rule as before")
        let scrollBox = LucideScrollSymbol.path.boundingBoxOfPath
        suite.expect(ScreenCaptureTool.scrolling.systemImageName == LucideScrollSymbol.name
                     && CaptureToolbarMode.captureScrolling.systemImageName == LucideScrollSymbol.name
                     && abs(scrollBox.minX - 2) < 0.01 && abs(scrollBox.maxX - 22) < 0.01
                     && abs(scrollBox.minY - 3) < 0.01 && abs(scrollBox.maxY - 21) < 0.01,
                     "scrolling capture wears Lucide's scroll, drawn inside its 24-point view box")
        let toolbarScroll = LucideScrollSymbol.image(pointSize: 21)
        suite.expect(toolbarScroll.isTemplate && toolbarScroll.size == CGSize(width: 24, height: 24)
                     && LucideScrollSymbol.image(pointSize: 21) === toolbarScroll,
                     "the scroll is a cached template image the size of the toolbar's other symbols")
        suite.expect(CaptureToolbarMode.groups(available: [.color]).isEmpty,
                     "the color picker alone leaves no mode buttons, so no stray separator")
        suite.expect(CaptureToolbarMode.groups(available: [.recording])
                        == [[.recordScreen, .recordPortion]],
                     "a mode without its tool installed is left off the toolbar")
        suite.expect(CaptureToolbarMode(tool: .recording, target: .window) == .recordPortion
                     && CaptureToolbarMode(tool: .screenshot, target: .window) == .captureWindow
                     && CaptureToolbarMode(tool: .text, target: .screen) == .text,
                     "every tool and target lands on a toolbar button")
        suite.expect(CaptureToolbarMode.allCases.allSatisfy {
            CaptureToolbarMode(tool: $0.tool, target: $0.target) == $0 && $0.tool.offers($0.target)
        }, "each toolbar button is a tool and target the tool offers")
        suite.expect(!CaptureToolbarMode.color.offersMarkup && !CaptureToolbarMode.captureScrolling.offersMarkup
                     && CaptureToolbarMode.allCases.filter { $0 != .color && $0 != .captureScrolling }
                        .allSatisfy(\.offersMarkup),
                     "Markup is offered wherever an area, window or screen is chosen, not for a scrolling page")
        func stored(_ value: String?) -> (String) -> String? { { _ in value } }
        suite.expect(ScreenCaptureTarget.remembered(for: .screenshot, stored: stored("window")) == .window
                     && ScreenCaptureTarget.remembered(for: .recording, stored: stored("window")) == .portion
                     && ScreenCaptureTarget.remembered(for: .recording, stored: stored("screen")) == .screen
                     && ScreenCaptureTarget.remembered(for: .text, stored: stored("screen")) == .portion
                     && ScreenCaptureTarget.remembered(for: .screenshot, stored: stored("bogus")) == .portion
                     && ScreenCaptureTarget.remembered(for: .screenshot, stored: stored(nil)) == .portion,
                     "the toolbar reopens on the last valid mode of each tool")

        // MARK: Timer button

        suite.expect(CaptureTimer.choices == [3, 5, 10]
                     && CaptureTimer.seconds(stored: 5, last: 10) == 5
                     && CaptureTimer.seconds(stored: 0, last: 10) == 10
                     && CaptureTimer.seconds(stored: 0, last: 0) == 3
                     && CaptureTimer.seconds(stored: 7, last: -1) == 3,
                     "the timer button always shows a time it can wait")
        let timerSuite = "com.vorssaint.tests.capture-timer." + UUID().uuidString
        let timers = UserDefaults(suiteName: timerSuite)!
        defer { timers.removePersistentDomain(forName: timerSuite) }
        for (tool, stored, last) in [
            (ScreenCaptureTool.screenshot, DefaultsKey.screenshotDelay, DefaultsKey.screenshotLastDelay),
            (.scrolling, DefaultsKey.screenshotDelay, DefaultsKey.screenshotLastDelay),
            (.recording, DefaultsKey.recorderCountdown, DefaultsKey.recorderLastCountdown)
        ] {
            func shown() -> Int {
                CaptureTimer.seconds(stored: timers.integer(forKey: stored), last: timers.integer(forKey: last))
            }
            timers.set(0, forKey: stored)
            CaptureTimer.choose(10, for: tool, in: timers)
            suite.expect(shown() == 10 && timers.integer(forKey: stored) == 0,
                         "a time picked on the \(tool) toolbar leaves Off in Settings alone")
            timers.set(3, forKey: stored)
            CaptureTimer.choose(5, for: tool, in: timers)
            suite.expect(shown() == 5 && timers.integer(forKey: stored) == 5,
                         "a time picked on the \(tool) toolbar is the one Settings shows")
            CaptureTimer.choose(0, for: tool, in: timers)
            suite.expect(shown() == 5 && timers.integer(forKey: stored) == 5, "the toolbar has no Off to pick")
            timers.set(0, forKey: last)
            timers.set(0, forKey: stored)
            CaptureTimer.settingChanged(from: 10, to: 0, for: tool, in: timers)
            suite.expect(shown() == 10, "turning the setting off keeps its time on the timer button")
        }
        suite.expect([DefaultsKey.screenshotLastDelay, DefaultsKey.recorderLastCountdown].allSatisfy {
            Defaults.registeredDefaults[$0] as? Int == 3 && SettingsBackupSupport.exportKeys().contains($0)
        }, "the timer button starts at three seconds and its time travels with a settings backup")

        // MARK: Toolbar placement

        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let size = CGSize(width: 600, height: 40)
        let start = ScreenshotSupport.captureToolbarFrame(size: size, bounds: display, stored: "")
        suite.expect(start.midX == display.midX && start.maxY == display.maxY - 32,
                     "the toolbar starts centered near the bottom, where the system's sits")
        suite.expect(ScreenshotSupport.captureToolbarFrame(size: size, bounds: display, stored: "x y") == start
                     && ScreenshotSupport.captureToolbarFrame(size: size, bounds: display, stored: "nan 1")
                        == start,
                     "an unreadable position falls back to the starting spot")
        let moved = CGRect(x: 100, y: 120, width: 600, height: 40)
        let position = ScreenshotSupport.captureToolbarStoredPosition(frame: moved, bounds: display)
        let back = ScreenshotSupport.captureToolbarFrame(size: size, bounds: display, stored: position)
        suite.expect(abs(back.minX - moved.minX) <= 1 && abs(back.minY - moved.minY) <= 1,
                     "a dragged toolbar reopens where it was left")
        let smaller = CGRect(x: 0, y: 0, width: 1024, height: 640)
        let corner = ScreenshotSupport.captureToolbarStoredPosition(
            frame: CGRect(x: 832, y: 852, width: 600, height: 40), bounds: display)
        let fitted = ScreenshotSupport.captureToolbarFrame(size: size, bounds: smaller, stored: corner)
        suite.expect(smaller.contains(fitted),
                     "on a smaller display the remembered spot still keeps the toolbar whole")
        let tiny = ScreenshotSupport.captureToolbarFrame(size: CGSize(width: 900, height: 40),
                                                         bounds: CGRect(x: 0, y: 0, width: 800, height: 600),
                                                         stored: "1 1")
        suite.expect(tiny.minX >= 0, "a toolbar wider than the display starts at its edge")
        let dragged = ScreenshotSupport.clampedCaptureToolbarOrigin(CGPoint(x: -500, y: 5000),
                                                                    size: size, bounds: display)
        suite.expect(dragged == CGPoint(x: 8, y: 900 - 40 - 8),
                     "dragging cannot push the toolbar off the display")

        // MARK: Clipboard

        for action in ScreenshotDefaultAction.allCases {
            let copied = ScreenshotSupport.effectiveDefaultAction(action, copiesToClipboard: true)
            suite.expect(action == .edit ? copied == .edit : copied == .saveAndCopy,
                         "with copying on, \(action) saves and copies the file")
            suite.expect(ScreenshotSupport.effectiveDefaultAction(action, copiesToClipboard: false) == action,
                         "with copying off, \(action) runs as chosen")
        }

        // MARK: Preferences

        let registered = Defaults.registeredDefaults
        suite.expect(registered[DefaultsKey.recorderFloatingThumbnail] as? Bool == true
                     && registered[DefaultsKey.recorderShowClicks] as? Bool == false
                     && registered[DefaultsKey.captureCopiesToClipboard] as? Bool == true
                     && registered[DefaultsKey.screenCaptureTarget] as? String == "portion"
                     && registered[DefaultsKey.recorderCaptureTarget] as? String == "portion"
                     && registered[DefaultsKey.captureToolbarPosition] as? String == "",
                     "the thumbnail and copying ship on, clicks off, and the toolbar opens on portion")
        let exported = SettingsBackupSupport.exportKeys()
        suite.expect([DefaultsKey.recorderFloatingThumbnail, DefaultsKey.recorderShowClicks,
                       DefaultsKey.captureCopiesToClipboard, DefaultsKey.screenCaptureTarget,
                       DefaultsKey.recorderCaptureTarget].allSatisfy(exported.contains),
                     "the new capture choices travel in backups")
        suite.expect(ScreenshotSupport.selectionOutlineDash.count == 2
                     && ScreenshotSupport.selectionHandleRadius >= 4,
                     "the editable area is outlined with dashes and grabbable round handles")

        // MARK: Capture hotspot

        let notched = ScreenshotSupport.HotspotDisplay(id: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                                       auxLeftWidth: 662, auxRightWidth: 662)
        let external = ScreenshotSupport.HotspotDisplay(id: 2, frame: CGRect(x: 1512, y: 0, width: 2000, height: 1000),
                                                        auxLeftWidth: nil, auxRightWidth: nil)
        let regions = ScreenshotSupport.captureHotspotRegions(for: [notched, external])
        suite.expect(regions.count == 2
                     && regions[0].rect == CGRect(x: 662, y: 977, width: 188, height: 5)
                     && regions[1].rect == CGRect(x: 2512 - 94, y: 995, width: 188, height: 5),
                     "the hotspot is the notch, and a notch-wide strip at the top center of other displays")
        suite.expect(ScreenshotSupport.captureHotspotDisplay(containing: CGPoint(x: 700, y: 982), in: regions) == 1
                     && ScreenshotSupport.captureHotspotDisplay(containing: CGPoint(x: 2512, y: 996), in: regions) == 2
                     && ScreenshotSupport.captureHotspotDisplay(containing: CGPoint(x: 700, y: 970), in: regions) == nil
                     && ScreenshotSupport.captureHotspotDisplay(containing: CGPoint(x: 100, y: 982), in: regions) == nil,
                     "only the top five points of the strip count, top edge included")
        let unnotched = ScreenshotSupport.captureHotspotRegions(for: [external])
        suite.expect(unnotched.first?.rect.width == ScreenshotSupport.captureHotspotFallbackWidth,
                     "without any notch the strip has a fixed width")
        suite.expect(Defaults.registeredDefaults[DefaultsKey.notchTopEdgeOpens] as? Bool == false,
                     "the hotspot ships off")

        // MARK: Clipboard only

        let clipboardPath = RecorderSupport.clipboardOnlyFolder.path
        suite.expect(RecorderSupport.isClipboardOnly(clipboardPath)
                     && RecorderSupport.isClipboardOnly(clipboardPath + "/")
                     && !RecorderSupport.isClipboardOnly("")
                     && !RecorderSupport.isClipboardOnly(NSHomeDirectory() + "/Desktop"),
                     "Clipboard only is recognized by its hidden folder and nothing else")
        suite.expect(clipboardPath.contains("/Caches/"),
                     "Clipboard only captures live in Caches, out of sight")

        // MARK: Strings

        for language in AppLanguage.allCases {
            let strings = FeatureStrings.captureToolbar(language)
            let values = Mirror(reflecting: strings).children.compactMap { $0.value as? String }
            suite.expect(values.count == 25 && values.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty },
                         "\(language.rawValue): every toolbar string is translated")
            suite.expect(values.allSatisfy { !$0.contains("\u{2014}") && !$0.contains("...") },
                         "\(language.rawValue): toolbar strings follow the punctuation rules")
            suite.expect(strings.stopHint.contains("⌃⌘⎋"),
                         "\(language.rawValue): the stop hint names the system's stop keys")
        }
    }
}
