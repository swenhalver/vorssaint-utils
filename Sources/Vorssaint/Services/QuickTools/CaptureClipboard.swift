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

/// A file on the clipboard before it has been written.
///
/// Saving a recording means drawing and encoding it again, which takes from
/// a second to many, and nobody who stopped a recording to paste it should
/// wait for that before the clipboard has it. So the clipboard is handed the
/// file at once, as a promise: other apps see a copied file and can offer
/// Paste, and only an app that actually pastes asks for it. That app is kept
/// waiting until the file is whole and in its folder, and is then given the
/// finished file, never a part of one. Once the file exists the promise is
/// replaced by the plain file, as if it had been copied then.
///
/// Whatever is copied after the promise was made stays: every write here
/// first checks that the clipboard still holds what this put there.
///
/// Made, kept, broken and withdrawn on the main thread. A paste may ask
/// from any thread.
final class CaptureClipboardPromise: NSObject, NSPasteboardItemDataProvider {
    private enum State {
        case pending
        case kept(URL)
        case gone
    }

    /// What this last put on the clipboard.
    private enum Placed { case promise, file, nothing }

    /// How long a paste is kept waiting. The system stops waiting itself
    /// after two minutes; giving up a little sooner leaves the pasting app
    /// with nothing rather than with a wait that ended on its own.
    static let patience: TimeInterval = 110

    private let pasteboard: NSPasteboard
    private let patience: TimeInterval
    private let condition = NSCondition()
    // Under the condition's lock.
    private var state = State.pending
    private var answering = 0
    // Main thread only.
    private var placed = Placed.promise
    /// The clipboard's change count right after the last write made here.
    private var changeCount = 0
    private var terminationObserver: NSObjectProtocol?

    /// Puts the promise on the clipboard. Nil when the clipboard refused it.
    init?(on pasteboard: NSPasteboard = .general, patience: TimeInterval = CaptureClipboardPromise.patience) {
        self.pasteboard = pasteboard
        self.patience = patience
        super.init()
        let item = NSPasteboardItem()
        guard item.setDataProvider(self, forTypes: [.fileURL]) else { return nil }
        if let bundleID = Bundle.main.bundleIdentifier { item.setString(bundleID, forType: .source) }
        // Clipboard histories skip what is marked as about to be replaced,
        // so none of them asks for the file just to keep a note of it. They
        // record the plain file that takes the promise's place.
        item.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        pasteboard.clearContents()
        guard pasteboard.writeObjects([item]) else { return nil }
        changeCount = pasteboard.changeCount
        // Quitting asks for everything still promised. Nothing may wait then.
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.resolve(.gone, over: false) }
    }

    deinit {
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    /// Whether the clipboard still holds what this put there.
    var holdsClipboard: Bool { pasteboard.changeCount == changeCount }

    /// Whether the file is still awaited.
    var isPending: Bool {
        if case .pending = current { return true }
        return false
    }

    /// The file exists. Anyone waiting to paste gets it, and the promise on
    /// the clipboard becomes the plain file. False when something else has
    /// been copied since, which is left as it is.
    @discardableResult
    func keep(_ url: URL) -> Bool {
        resolve(.kept(url), over: true)
        guard holdsClipboard else { return false }
        reconcile()
        return true
    }

    /// There will be no file after all. The promise comes off the
    /// clipboard, unless something else has been copied since. A promise
    /// already kept stays kept.
    func breakPromise() {
        resolve(.gone, over: false)
        reconcile()
    }

    /// Takes the file off the clipboard again, promised or already there,
    /// for when the file itself is thrown away.
    func withdraw() {
        resolve(.gone, over: true)
        reconcile()
    }

    /// `over` lets the new state replace one already decided.
    private func resolve(_ next: State, over: Bool) {
        condition.lock()
        if over {
            state = next
        } else if case .pending = state {
            state = next
        }
        condition.broadcast()
        condition.unlock()
    }

    private var current: State {
        condition.lock()
        defer { condition.unlock() }
        return state
    }

    /// Makes the clipboard say what has been decided, as long as it still
    /// holds what this put there. A paste being answered gets its answer
    /// first: the promise it asked must not leave the clipboard under it.
    private func reconcile() {
        guard holdsClipboard else { return }
        condition.lock()
        let busy = answering > 0
        let decided = state
        condition.unlock()
        guard !busy else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [self] in reconcile() }
            return
        }
        switch decided {
        case .pending:
            return
        case .kept(let url):
            guard placed != .file else { return }
            guard CaptureClipboard.copyFile(url, to: pasteboard) else { return }
            placed = .file
        case .gone:
            guard placed != .nothing else { return }
            pasteboard.clearContents()
            placed = .nothing
        }
        changeCount = pasteboard.changeCount
    }

    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                    provideDataForType type: NSPasteboard.PasteboardType) {
        guard let url = waitForFile() else { return }
        item.setString(url.absoluteString, forType: .fileURL)
    }

    /// Waits for the file. On the main thread the run loop keeps turning
    /// meanwhile: the export reports back through it, and so do the event
    /// taps and timers of everything else the app is doing.
    private func waitForFile() -> URL? {
        let deadline = Date().addingTimeInterval(patience)
        condition.lock()
        answering += 1
        if Thread.isMainThread {
            while case .pending = state, Date() < deadline {
                condition.unlock()
                RunLoop.current.run(mode: .default, before: min(deadline, Date().addingTimeInterval(0.05)))
                condition.lock()
            }
        } else {
            while case .pending = state, condition.wait(until: deadline) {}
        }
        answering -= 1
        let decided = state
        condition.unlock()
        if case .kept(let url) = decided { return url }
        return nil
    }
}
