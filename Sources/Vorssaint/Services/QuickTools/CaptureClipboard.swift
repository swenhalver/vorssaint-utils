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
