// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox

/// Editor tools popover: which tools the rail shows, the order rows are
/// dragged into, and the digits that follow the visible rail.
enum ScreenshotToolRailTests {
    static func run(_ suite: TestSuite) {
        typealias Tool = ScreenshotSupport.Tool

        suite.expect(Tool.hiddenTools(from: "line,redact,line,bogus,select,image") == [.line, .redact]
                && Tool.hiddenTools(from: nil).isEmpty && Tool.hiddenTools(from: "").isEmpty,
               "hidden tools parse without duplicates, unknown ids, Select or the content-only image")
        suite.expect(!Tool.select.canHideFromRail && !Tool.image.canHideFromRail
                && Tool.editorTools.filter { $0 != .select }.allSatisfy(\.canHideFromRail),
               "every rail tool except Select can be hidden")
        suite.expect(Tool.settingHidden(true, for: .select, hiddenRaw: "") == ""
                && Tool.settingHidden(true, for: .redact, hiddenRaw: "line") == "line,redact"
                && Tool.settingHidden(false, for: .line, hiddenRaw: "redact,line") == "redact",
               "Select cannot be unticked, and storage keeps the canonical order")
        suite.expect(Tool.hiddenStorage([.redact, .line, .select]) == "line,redact",
               "hidden storage drops tools that cannot be hidden")

        let order = "arrow,select,line,text,crop"
        let rail = Tool.railTools(orderRaw: order, hiddenRaw: "line,crop")
        suite.expect(rail.prefix(3) == [.arrow, .select, .text] && !rail.contains(.line) && !rail.contains(.crop)
                && Tool.ordered(from: order).prefix(5) == [.arrow, .select, .line, .text, .crop],
               "the rail skips hidden tools while the popover keeps them in place")

        suite.expect(Tool.shortcutTool(number: 3, orderRaw: order, enabled: true, hiddenRaw: "line") == .text
                && Tool.shortcutTool(number: 3, orderRaw: order, enabled: true) == .line
                && Tool.shortcutNumber(for: .text, orderRaw: order, enabled: true, hiddenRaw: "line") == 3
                && Tool.shortcutNumber(for: .line, orderRaw: order, enabled: true, hiddenRaw: "line") == nil,
               "digits map to the visible rail order and hidden tools take no number")
        suite.expect(Tool.shortcutLabel(for: .line, orderRaw: order, bindingsRaw: "", enabled: true,
                                        hiddenRaw: "line") == nil
                && Tool.shortcutLabel(for: .text, orderRaw: order, bindingsRaw: "", enabled: true,
                                      hiddenRaw: "line") == "3",
               "badges follow the visible rail")

        let lKey = GlobalShortcut(keyCode: Int64(kVK_ANSI_L), modifiers: [])
        let bound = Tool.bindingsStorage([.line: lKey])
        suite.expect(Tool.shortcutTool(keyCode: lKey.keyCode, modifiers: [], orderRaw: order,
                                       bindingsRaw: bound, enabled: true) == .line
                && Tool.shortcutTool(keyCode: lKey.keyCode, modifiers: [], orderRaw: order,
                                     bindingsRaw: bound, enabled: true, hiddenRaw: "line") == nil
                && Tool.bindings(from: bound)[.line] == lKey,
               "a hidden tool's custom key does nothing but stays saved for when it returns")
        suite.expect(Tool.shortcutTool(keyCode: Int64(kVK_ANSI_3), modifiers: [], number: 3, orderRaw: order,
                                       bindingsRaw: "", enabled: true, hiddenRaw: "line") == .text,
               "a pressed digit selects the visible tool in that slot")

        let digitTwo = Tool.assigningShortcut(2, to: .crop, orderRaw: order, hiddenRaw: "select")
        suite.expect(Tool.railTools(orderRaw: digitTwo.map(\.rawValue).joined(separator: ","),
                                    hiddenRaw: "select").prefix(2) == [.arrow, .crop],
               "recording a digit moves the tool into that visible slot")
        let digitTwoLine = Tool.assigningShortcut(2, to: .crop, orderRaw: order, hiddenRaw: "line")
        suite.expect(digitTwoLine.prefix(5) == [.arrow, .crop, .select, .line, .text],
               "hidden tools keep their place around a digit move")
        suite.expect(Tool.assigningShortcut(2, to: .crop, orderRaw: order)
                == Tool.assigningShortcut(2, to: .crop, orderRaw: order, hiddenRaw: ""),
               "with nothing hidden, digit moves behave exactly as before")

        suite.expect(Tool.moving(.crop, toOffset: 0, orderRaw: order).hasPrefix("crop,arrow,select,line,text")
                && Tool.moving(.arrow, toOffset: 3, orderRaw: order).hasPrefix("select,line,arrow,text,crop")
                && Tool.moving(.select, toOffset: 99, orderRaw: order).hasSuffix(",select")
                && Tool.moving(.text, toOffset: 3, orderRaw: order) == Tool.ordered(from: order)
                    .map(\.rawValue).joined(separator: ","),
               "dropping a row inserts it before the target offset, like the old up and down buttons")
        suite.expect(Tool.moving(.arrow, toOffset: 2, orderRaw: order).hasPrefix("select,arrow")
                && Tool.moving(.select, toOffset: 0, orderRaw: order).hasPrefix("select,arrow"),
               "a one-step drop matches a single up or down move")
        suite.expect(!Tool.dropChangesOrder(.line, toOffset: 2, orderRaw: order)
                && !Tool.dropChangesOrder(.line, toOffset: 3, orderRaw: order)
                && Tool.dropChangesOrder(.line, toOffset: 1, orderRaw: order),
               "dropping a row onto its own place draws no insertion line")

        suite.expect(Tool.startingTool(remembered: "line", hiddenRaw: "line") == .select
                && Tool.startingTool(remembered: "select", hiddenRaw: "arrow") == .select
                && Tool.startingTool(remembered: "line", hiddenRaw: "") == .line
                && Tool.visible(.redact, hiddenRaw: "redact") == .select
                && Tool.visible(.select, hiddenRaw: "select") == .select,
               "a hidden remembered or current tool falls back to Select")

        suite.expect(Defaults.registeredDefaults[DefaultsKey.screenshotHiddenTools] as? String == ""
                && SettingsBackupSupport.exportKeys().contains(DefaultsKey.screenshotHiddenTools),
               "every tool ships on the rail, and hidden tools travel in settings backups")
        suite.expect(AppLanguage.allCases.allSatisfy {
                    !FeatureStrings.screenshot($0).toolShowOnRail.isEmpty
                    && FeatureStrings.screenshot($0).toolShortcutsCaption.contains("1")
                },
               "the rail checkbox label and the caption exist in every language")
    }
}
