// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit

/// Puts a saved capture on the clipboard as a file, the way Finder's Copy
/// does, so pasting into Mail, Messages, Slack or a Finder window brings the
/// file itself.
enum CaptureClipboard {
    @discardableResult
    static func copyFile(_ url: URL, to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        guard pasteboard.writeObjects([url as NSURL]) else { return false }
        pasteboard.declareVorssaintSource()
        return true
    }

    /// The same, only when the person keeps copying on (the default).
    @discardableResult
    static func copyIfWanted(_ url: URL) -> Bool {
        guard ScreenshotSupport.capturesCopyToClipboard() else { return false }
        return copyFile(url)
    }

    /// Takes a copied file off the clipboard again, for when the file itself
    /// is thrown away. `changeCount` is the clipboard's count right after
    /// the copy: once anything else has been copied the count has moved on,
    /// and what is there now is left alone.
    @discardableResult
    static func withdraw(changeCount: Int, from pasteboard: NSPasteboard = .general) -> Bool {
        guard pasteboard.changeCount == changeCount else { return false }
        pasteboard.clearContents()
        return true
    }
}

/// A file on the clipboard before it has been written: the plain link to
/// where it is going to be.
///
/// Saving a recording means drawing and encoding it again, which takes from
/// a second to many, and nobody who stopped a recording to paste it should
/// wait for that before the clipboard has it. So the place the file will be
/// saved is decided when the recording stops, and that place is copied at
/// once, exactly as the finished file would be. The file arrives there whole,
/// in one step, when it is ready. A paste made before then pastes a link to
/// a file that is not there yet, and nothing waits on anything.
///
/// The place is spoken for meanwhile, so nothing else saved in between is
/// given the same name. Whatever is copied after the link stays: every later
/// write here first checks that the clipboard still holds what this put there.
///
/// Used on the main thread.
final class CaptureClipboardLink {
    /// Where the file is going to be.
    let destination: URL
    private let pasteboard: NSPasteboard
    /// What this has on the clipboard, as far as it knows.
    private var copied: URL?
    /// The clipboard's change count right after the last write made here.
    private var changeCount: Int
    /// True until the file is saved or given up.
    private(set) var isOpen = true
    /// Whether the place is still held against other names.
    private var speaks = true

    /// Copies the link. Nil when the clipboard refused it.
    init?(to destination: URL, on pasteboard: NSPasteboard = .general) {
        guard CaptureClipboard.copyFile(destination, to: pasteboard) else { return nil }
        self.destination = destination
        self.pasteboard = pasteboard
        copied = destination
        changeCount = pasteboard.changeCount
        Self.speak(for: destination)
    }

    deinit { stopSpeaking() }

    /// Whether the clipboard still holds what this put there.
    var holdsClipboard: Bool { pasteboard.changeCount == changeCount }

    /// The file is saved, at `saved`. Where that is the place the link
    /// named, as it nearly always is, the clipboard is already right. Where
    /// the file had to go somewhere else, the clipboard is pointed there.
    /// False when something else has been copied since, which is left as it
    /// is.
    @discardableResult
    func confirm(_ saved: URL) -> Bool {
        close()
        guard holdsClipboard else { return false }
        guard copied?.standardizedFileURL.path != saved.standardizedFileURL.path else { return true }
        guard CaptureClipboard.copyFile(saved, to: pasteboard) else { return false }
        copied = saved
        changeCount = pasteboard.changeCount
        return true
    }

    /// There will be no file, or it was thrown away: the link comes off the
    /// clipboard, unless something else has been copied since.
    @discardableResult
    func withdraw() -> Bool {
        close()
        guard holdsClipboard else { return false }
        guard copied != nil else { return true }
        pasteboard.clearContents()
        copied = nil
        changeCount = pasteboard.changeCount
        return true
    }

    private func close() {
        isOpen = false
        stopSpeaking()
    }

    /// A saved file holds its own name, and a file given up needs none.
    private func stopSpeaking() {
        guard speaks else { return }
        speaks = false
        Self.lock.lock()
        Self.spokenFor.remove(destination.standardizedFileURL.path)
        Self.lock.unlock()
    }

    // MARK: Places spoken for

    private static let lock = NSLock()
    private static var spokenFor = Set<String>()

    /// Whether a link has named this place for a file still on its way.
    /// Anything choosing a name in the same folder asks first.
    static func isSpokenFor(_ url: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return spokenFor.contains(url.standardizedFileURL.path)
    }

    private static func speak(for url: URL) {
        lock.lock()
        spokenFor.insert(url.standardizedFileURL.path)
        lock.unlock()
    }
}
