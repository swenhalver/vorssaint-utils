// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Reusable controls for screenshot tool order, rail visibility and
/// shortcut assignments. Rows are reordered by dragging; the checkbox at the
/// start of a row puts the tool on the editor's rail or takes it off.
struct ScreenshotToolOrderControls: View {
    static let reorderType = UTType(exportedAs: "com.vorssaint.utils.screenshot-tool.reorder")
    @ObservedObject private var l10n = L10n.shared
    @Binding var orderRaw: String
    @Binding var shortcutsEnabled: Bool
    var showsTitle = true
    @AppStorage(DefaultsKey.screenshotToolShortcuts) private var bindingsRaw = ""
    @AppStorage(DefaultsKey.screenshotHiddenTools) private var hiddenRaw = ""
    @State private var recordingTool: ScreenshotSupport.Tool?
    @State private var errorText: String?
    @State private var dragging: ScreenshotSupport.Tool?
    /// Where the dragged row would land, as an offset into `orderedTools`.
    @State private var dropOffset: Int?
    @StateObject private var keyboard = ScreenshotShortcutContext()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(l10n.language)
    }

    private var movementStrings: ClipboardFeatureStrings {
        FeatureStrings.clipboard(l10n.language)
    }

    private var orderedTools: [ScreenshotSupport.Tool] {
        ScreenshotSupport.Tool.ordered(from: orderRaw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsTitle {
                Text(strings.toolShortcutsTitle)
                    .font(.headline)
            }

            Toggle(strings.toolShortcutsToggle, isOn: $shortcutsEnabled)
            Text(strings.toolShortcutsCaption)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 2) {
                ForEach(Array(orderedTools.enumerated()), id: \.element) { index, tool in
                    toolRow(tool)
                        .overlay(alignment: .top) {
                            insertionLine(visible: dropOffset == index).offset(y: -2)
                        }
                        .overlay(alignment: .bottom) {
                            insertionLine(visible: index == orderedTools.count - 1
                                          && dropOffset == orderedTools.count).offset(y: 2)
                        }
                        .onDrop(of: [Self.reorderType], delegate: ScreenshotToolDropDelegate(
                            index: index, tool: tool, orderRaw: orderRaw,
                            dragging: $dragging, dropOffset: $dropOffset, drop: drop))
                    if tool != orderedTools.last {
                        Divider().padding(.leading, 50)
                    }
                }
            }
            .onDrop(of: [Self.reorderType], delegate: ScreenshotToolDragCleanupDelegate(
                dragging: $dragging, dropOffset: $dropOffset))

            Text(errorText ?? (recordingTool == nil ? " "
                : ShortcutRecordingCaption.text(l10n.s, canClear: true)))
                .font(.caption)
                .foregroundStyle(errorText == nil ? Color.secondary : .orange)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)
                .accessibilityHidden(errorText == nil && recordingTool == nil)

            HStack {
                Spacer()
                Button(l10n.s.shortcutReset) {
                    orderRaw = ScreenshotSupport.Tool.defaultOrderStorage
                    bindingsRaw = ""
                    hiddenRaw = ""
                    errorText = nil
                }
                .disabled(orderRaw == ScreenshotSupport.Tool.defaultOrderStorage && bindingsRaw.isEmpty
                          && ScreenshotSupport.Tool.hiddenTools(from: hiddenRaw).isEmpty)
            }
        }
        .onChange(of: l10n.language) { _, _ in errorText = nil }
        .onAppear { keyboard.start() }
        .onDisappear {
            keyboard.stop()
            dragging = nil
            dropOffset = nil
        }
    }

    private func insertionLine(visible: Bool) -> some View {
        Capsule()
            .fill(Color.accentColor)
            .frame(height: 2)
            .padding(.leading, 24)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func isHidden(_ tool: ScreenshotSupport.Tool) -> Bool {
        ScreenshotSupport.Tool.hiddenTools(from: hiddenRaw).contains(tool)
    }

    private func showsOnRail(_ tool: ScreenshotSupport.Tool) -> Binding<Bool> {
        Binding(get: { !isHidden(tool) }, set: { shown in
            hiddenRaw = ScreenshotSupport.Tool.settingHidden(!shown, for: tool, hiddenRaw: hiddenRaw)
        })
    }

    private func dragProvider(_ tool: ScreenshotSupport.Tool) -> NSItemProvider {
        dragging = tool
        dropOffset = nil
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: Self.reorderType.identifier,
                                            visibility: .ownProcess) { completion in
            completion(Data(tool.rawValue.utf8), nil)
            return nil
        }
        return provider
    }

    private func drop(_ tool: ScreenshotSupport.Tool, at offset: Int) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
            orderRaw = ScreenshotSupport.Tool.moving(tool, toOffset: offset, orderRaw: orderRaw)
        }
    }

    private func toolRow(_ tool: ScreenshotSupport.Tool) -> some View {
        let index = orderedTools.firstIndex(of: tool) ?? 0
        let hidden = isHidden(tool)
        let title = tool.screenshotTitle(strings)

        return HStack(spacing: 7) {
            Toggle(isOn: showsOnRail(tool)) { Text(title) }
                .labelsHidden()
                .toggleStyle(.checkbox)
                .disabled(!tool.canHideFromRail)
                .help(strings.toolShowOnRail)
                .accessibilityLabel(title + ": " + strings.toolShowOnRail)

            HStack(spacing: 7) {
                Image(systemName: tool.screenshotSymbolName)
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .opacity(hidden ? 0.4 : 1)
            .contentShape(Rectangle())
            .modifier(ScreenshotToolDragHandle(provider: { dragProvider(tool) }))
            // Dragging has a keyboard and VoiceOver equivalent on the name.
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: movementStrings.moveUp) {
                if index > 0 { drop(tool, at: index - 1) }
            }
            .accessibilityAction(named: movementStrings.moveDown) {
                if index < orderedTools.count - 1 { drop(tool, at: index + 2) }
            }

            Group {
                if ScreenshotSupport.Tool.bindings(from: bindingsRaw)[tool] != nil {
                    Button {
                        var bindings = ScreenshotSupport.Tool.bindings(from: bindingsRaw)
                        bindings[tool] = nil
                        bindingsRaw = ScreenshotSupport.Tool.bindingsStorage(bindings)
                        errorText = nil
                    } label: {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 22)
                            .background(Color.primary.opacity(0.045),
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .help(l10n.s.shortcutReset)
                    .accessibilityLabel(title + ": " + l10n.s.shortcutReset)
                } else {
                    Color.clear.frame(width: 20, height: 22)
                }
            }
            .opacity(hidden ? 0.4 : 1)

            shortcutRecorder(for: tool)
                .opacity(hidden ? 0.4 : shortcutsEnabled ? 1 : 0.48)

            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 22)
                .contentShape(Rectangle())
                .modifier(ScreenshotToolDragHandle(provider: { dragProvider(tool) }))
                .accessibilityHidden(true)
        }
        .frame(minHeight: 26)
        .contentShape(Rectangle())
        .opacity(dragging == tool && dropOffset != nil ? 0.45 : 1)
    }

    private func shortcutRecorder(for tool: ScreenshotSupport.Tool) -> some View {
        let binding = ScreenshotSupport.Tool.activeBindings(
            from: bindingsRaw, capsLockOn: keyboard.capsLockOn)[tool]
        // The position digit is a title, not a shortcut: the field shows it
        // as its empty state so nothing else (Delete, reset) treats it as a
        // recorded key.
        let label = ScreenshotSupport.Tool.shortcutLabel(
            for: tool, orderRaw: orderRaw, bindingsRaw: bindingsRaw, enabled: true,
            capsLockOn: keyboard.capsLockOn)
        return ShortcutRecorderButton(
            shortcut: binding ?? .keepAwakeDefault,
            isEnabled: true,
            waitingTitle: l10n.s.shortcutPressKeys,
            requiresModifier: false,
            emptyTitle: binding == nil ? (label ?? l10n.s.shortcutNone) : nil,
            clearAction: { assign(nil, to: tool) },
            notCapturedAction: { errorText = l10n.s.shortcutNotCaptured },
            recordingChanged: { recording in
                recordingTool = recording ? tool : nil
                if recording { errorText = nil }
            },
            captureWithFlagsAction: { shortcut, flags in
                assign(shortcut, to: tool, capsLockOn: flags.contains(.maskAlphaShift))
            },
            invalidAction: { errorText = l10n.s.shortcutNotCaptured },
            captureAction: { assign($0, to: tool, capsLockOn: keyboard.capsLockOn) })
            .frame(width: 86)
            .accessibilityLabel(tool.screenshotTitle(strings))
    }

    /// A digit moves the tool and skips every conflict check. Anything else
    /// has to be free before it is saved; a rejection leaves the previous
    /// binding in place and says who owns the key.
    private func assign(_ shortcut: GlobalShortcut?, to tool: ScreenshotSupport.Tool,
                        capsLockOn: Bool = false) {
        let digit = shortcut.flatMap { ScreenshotSupport.Tool.shortcutDigit($0, capsLockOn: capsLockOn) }
        if let shortcut, digit == nil, let rejection = ScreenshotSupport.Tool.bindingRejection(
            for: shortcut, excluding: tool, bindingsRaw: bindingsRaw,
            roleConflict: { GlobalShortcutRole.conflict(for: $0, excluding: nil) },
            windowLayoutConflict: { WindowLayoutService.shared.shortcutConflictTitle($0) },
            systemConflict: { $0.conflictsWithSystemShortcut }) {
            let reason: String
            switch rejection {
            case .reserved:
                reason = strings.toolShortcutReserved
            case .tool(let other):
                reason = String(format: l10n.s.shortcutConflictFormat, other.screenshotTitle(strings))
            case .role(let role):
                reason = String(format: l10n.s.shortcutConflictFormat, role.title(l10n.s))
            case .windowLayout(let title):
                reason = String(format: l10n.s.shortcutConflictFormat, title)
            case .system:
                reason = String(format: l10n.s.shortcutConflictFormat, "macOS")
            }
            errorText = tool.screenshotTitle(strings) + " · " + shortcut.displayString + "\n" + reason
            return
        }
        let assignment = ScreenshotSupport.Tool.assigningBinding(
            shortcut, digit: digit, to: tool, orderRaw: orderRaw, bindingsRaw: bindingsRaw,
            hiddenRaw: hiddenRaw)
        orderRaw = assignment.orderRaw
        bindingsRaw = assignment.bindingsRaw
        errorText = nil
    }
}

/// The parts of a row that pick it up: the icon and name, and the grip at
/// the trailing edge. The checkbox and shortcut field keep their clicks.
private struct ScreenshotToolDragHandle: ViewModifier {
    let provider: () -> NSItemProvider
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .onDrag(provider)
            .onHover { inside in
                guard inside != hovering else { return }
                hovering = inside
                if inside { NSCursor.openHand.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if hovering { NSCursor.pop() }
                hovering = false
            }
    }
}

/// Each row splits into a top and a bottom half: hovering the top half
/// drops before the row, the bottom half after it.
private struct ScreenshotToolDropDelegate: DropDelegate {
    let index: Int
    let tool: ScreenshotSupport.Tool
    let orderRaw: String
    @Binding var dragging: ScreenshotSupport.Tool?
    @Binding var dropOffset: Int?
    let drop: (ScreenshotSupport.Tool, Int) -> Void

    private static let rowHeight: CGFloat = 26

    private func offset(for info: DropInfo) -> Int {
        info.location.y < Self.rowHeight / 2 ? index : index + 1
    }

    private func update(_ info: DropInfo) {
        guard let dragging else { return }
        let offset = offset(for: info)
        let target = ScreenshotSupport.Tool.dropChangesOrder(dragging, toOffset: offset, orderRaw: orderRaw)
            ? offset : nil
        if dropOffset != target { dropOffset = target }
    }

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func dropEntered(info: DropInfo) { update(info) }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        update(info)
        return DropProposal(operation: dragging == nil ? .forbidden : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        defer {
            dragging = nil
            dropOffset = nil
        }
        guard let dragging else { return false }
        let offset = offset(for: info)
        if ScreenshotSupport.Tool.dropChangesOrder(dragging, toOffset: offset, orderRaw: orderRaw) {
            drop(dragging, offset)
        }
        return true
    }
}

/// Catches drops between rows (dividers, padding) so a cancelled or missed
/// drop never leaves the insertion line behind.
private struct ScreenshotToolDragCleanupDelegate: DropDelegate {
    @Binding var dragging: ScreenshotSupport.Tool?
    @Binding var dropOffset: Int?

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: dragging == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) { dropOffset = nil }

    func performDrop(info: DropInfo) -> Bool {
        let handled = dragging != nil
        dragging = nil
        dropOffset = nil
        return handled
    }
}

/// Only visible editor/shortcut controls observe keyboard context. Saved
/// preferences stay unchanged; badges reflect which bindings can work now.
final class ScreenshotShortcutContext: ObservableObject {
    @Published private(set) var capsLockOn = false
    private var flagsMonitor: Any?
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard flagsMonitor == nil else { return }
        updateCapsLock(NSEvent.modifierFlags)
        flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.updateCapsLock(event.modifierFlags)
            return event
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: GlobalShortcut.keyboardLayoutDidChange, object: nil, queue: .main
        ) { [weak self] _ in self?.objectWillChange.send() })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateCapsLock(NSEvent.modifierFlags) })
    }

    private func updateCapsLock(_ flags: NSEvent.ModifierFlags) {
        let locked = flags.contains(.capsLock)
        if capsLockOn != locked { capsLockOn = locked }
    }

    func stop() {
        if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        flagsMonitor = nil
        observers.removeAll()
    }

    deinit { stop() }
}
