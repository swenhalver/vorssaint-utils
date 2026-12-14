// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import Darwin

enum ScreenshotCanvasModelTests {
    /// Stands in for the app defaults, so switching tools in a test never
    /// writes the test process's own.
    enum UserDefaults {
        final class Store {
            private(set) var values: [String: Any] = [:]
            func set(_ value: Any?, forKey key: String) { values[key] = value }
        }
        static let standard = Store()
    }

    class Fixture {
        var baseImage: CGImage
        var imageSize: CGSize { CGSize(width: baseImage.width, height: baseImage.height) }
        var annotations: [ScreenshotSupport.Annotation] = []
        var selectedID: UUID?
        var selectedIDs: Set<UUID> = []
        var marqueeRect: CGRect?
        var marqueeBase: Set<UUID>?
        var pixelSelection: ScreenshotPixelSelection?
        enum PixelDraw { case replace, add, subtract, move }
        var pixelDraw: PixelDraw?
        var pixelSelectionBase: ScreenshotPixelSelection?
        /// What the canvas would show; the base alone unless a test says.
        var composite: CGImage?
        func visibleComposite() -> CGImage? { composite ?? baseImage }
        var pressedID: UUID?
        var moveOrigins: [ScreenshotSupport.Annotation] = []
        static var copiedMarks: (annotations: [ScreenshotSupport.Annotation], changeCount: Int)?
        var draftID: UUID?
        var editingSelectedAnnotation = false
        var color: ScreenshotSupport.ColorID = .red
        var stroke: ScreenshotSupport.StrokeID = .medium
        var arrowStyle: ScreenshotSupport.ArrowStyleID = .filled
        var sticker: ScreenshotSupport.StickerID = .check
        var textSize = 24
        var textStyle: ScreenshotSupport.TextStyleID = .plain
        var blurLevel = ScreenshotSupport.BlurStrength.defaultLevel
        var blurStyle: ScreenshotSupport.BlurStyleID = .pixelate
        var blurTextOnly = false
        var toolStyles = ScreenshotSupport.ToolStyles(textSize: 24)
        var showingStyle = false
        var cropResizeOrigin: CGRect?
        var cropMoveOrigin: CGRect?
        var cropSelectionOrigin: CGRect?
        var cropLoupePoint: CGPoint?
        let currentDisplayZoom: CGFloat = 1
        var editingText = ""
        var newTextID: UUID?
        var cropDraft: CGRect?
        let scale: CGFloat = 1
        var tool: ScreenshotSupport.Tool = .select
        var expansionFill = ScreenshotCanvasSupport.Fill.white
        var expansionDraft: CGRect?
        var expansionHandle: ScreenshotSupport.Handle?
        var expansionStartPoint: CGPoint?
        var expansionRejected = false
        var pixelated: [Int: CGImage] = [:]
        var softBlurred: [Int: CGImage] = [:]
        var textRuns: [CGRect]?
        var textWords: [ScreenshotSupport.RecognizedWord] = []
        var carriedRuns: [ObjectIdentifier: [CGRect]] = [:]
        typealias HistoryState = (image: CGImage, annotations: [ScreenshotSupport.Annotation],
                                  look: ScreenshotSupport.CanvasLook)
        var undoStack: [HistoryState] = []
        var redoStack: [HistoryState] = []
        var restoringHistory = false
        var holdingSlider = false
        static let undoLimit = 60
        /// Mirrors the editor's memory budget: full frames dominate it, and
        /// states sharing one capture are charged once.
        static var undoByteBudget = 256 << 20
        static let undoAnnotationBytes = 512
        var isDirty = false
        weak var cleanImage: CGImage?
        var cleanAnnotations: [ScreenshotSupport.SavedAnnotation] = []
        var backdropStyle = ScreenshotSupport.BackdropStyle()
        var cleanBackdropStyle = ScreenshotSupport.BackdropStyle()
        var watermarkStyle = ScreenshotSupport.WatermarkStyle()
        var cleanWatermarkStyle = ScreenshotSupport.WatermarkStyle()
        var annotationShadowsEnabled = false, spotlightDimStrength: CGFloat = 0.5
        var cleanAnnotationShadowsEnabled = false, cleanSpotlightDimStrength: CGFloat = 0.5
        var textSelectionAnchor: CGPoint?
        var selectedWordIndexes: [Int] = []
        var activeHandle: ScreenshotSupport.Handle?
        var dragRegistered = false
        var copiesOnMove = false
        var dragStart: CGPoint = .zero
        var duplicateOffset: CGFloat { 16 * scale }
        var moveOrigin: CGRect = .zero
        var movePoints: [CGPoint] = []
        var undoCoalescing: (key: String, time: TimeInterval)?
        var lastDragPoint: CGPoint?
        var gestureTool: ScreenshotSupport.Tool = .select
        var commandHeld = false
        var pointerTool: ScreenshotSupport.Tool {
            commandHeld && ![.crop, .expandCanvas].contains(tool) ? .select : tool
        }
        var pressCommittedText = false
        var dragModifiers = ScreenshotSupport.DragModifiers()
        static let undoCoalescingInterval: TimeInterval = 1
        var readoutFlashes = 0
        func flashPositionReadout() { readoutFlashes += 1 }
        init(image: CGImage) { baseImage = image }
        func clearTextSelection() {}
        func recognizeText() {}
        func recognizeQRCodes() {}
        func ensureBlurSamplesForAnnotations() {}
        @discardableResult
        func ensureBlurSample(_ style: ScreenshotSupport.BlurStyleID, level: Int) -> Bool { true }
        func pruneCarriedRuns() {}
        func reloadBackdropImageIfNeeded() {}
        func reloadWatermarkImageIfNeeded() {}
    }

    struct CloseController {
        struct NSWindow {}

        final class NSAlert {
            static var response = NSApplication.ModalResponse.alertSecondButtonReturn
            static var shown = 0
            var messageText = "", informativeText = ""
            var alertStyle: AppKit.NSAlert.Style = .warning
            func addButton(withTitle title: String) {}
            func runModal() -> NSApplication.ModalResponse {
                Self.shown += 1
                return Self.response
            }
        }

        let model: Host
        let strings = FeatureStrings.screenshot(.enUS)
    }

    /// Command-V with a pasteboard lane that waits until the test runs it
    /// and a clipboard that is never the user's.
    enum Paste {
        final class NSPasteboard {
            static let general = NSPasteboard()
        }
        final class GeneralPasteboardAccess {
            static let shared = GeneralPasteboardAccess()
            private var pending: [() -> Void] = []
            private(set) var isRunning = false
            var queued: Int { pending.count }
            func async<T>(_ work: @escaping () -> T, then completion: @escaping (T) -> Void) {
                pending.append { [unowned self] in
                    isRunning = true
                    let value = work()
                    isRunning = false
                    completion(value)
                }
            }
            func run() {
                let jobs = pending
                pending = []
                jobs.forEach { $0() }
            }
        }
        enum ScreenshotService {
            typealias Capture = ClipboardHistoryImageEditorTests.ScreenshotSelectionController.Capture
            static var image: NSImage?
            static var reads = 0
            static var decodes = 0
            static var offLane = false
            static func clipboardImage(from pasteboard: NSPasteboard) -> NSImage? {
                reads += 1
                offLane = offLane || !GeneralPasteboardAccess.shared.isRunning
                return image
            }
            static func imageCapture(from image: NSImage) -> Capture? {
                decodes += 1
                offLane = offLane || !GeneralPasteboardAccess.shared.isRunning
                return ClipboardHistoryImageEditorTests.ScreenshotService.imageCapture(from: image)
            }
        }
        enum NSSound {
            static var beeps = 0
            static func beep() { beeps += 1 }
        }
        class Fixture {
            var window: AnyObject? = NSObject()
            let model: ScreenshotCanvasModelTests.Host
            init(model: ScreenshotCanvasModelTests.Host) { self.model = model }
        }
    }

    private static func leavingExpansion(_ suite: TestSuite) {
        let host = Host(image: ScreenshotCanvasSupportTests.image(width: 40, height: 40))
        host.tool = .expandCanvas
        host.expansionDraft = CGRect(x: 0, y: 0, width: 60, height: 40)
        host.leaveCanvasExpansion()
        suite.expect(host.tool == .expandCanvas && host.expansionDraft == nil,
                     "escape during an expansion drag drops the drag and keeps the tool")
        host.leaveCanvasExpansion()
        suite.expect(host.tool == .select && host.imageSize == CGSize(width: 40, height: 40),
                     "escape in expand canvas at rest leaves the tool like crop, without changing the canvas")
    }

    private static func copyingMarks(_ suite: TestSuite) {
        let host = Host(image: frame(width: 200, height: 200))
        let box = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 10, y: 10, width: 40, height: 30))
        let one = ScreenshotSupport.Annotation(tool: .counter, rect: CGRect(x: 150, y: 150, width: 0, height: 0),
                                               number: 1)
        host.annotations = [box, one]
        host.beginDrag(at: CGPoint(x: 30, y: 25), copying: true)
        host.continueDrag(to: CGPoint(x: 90, y: 85))
        host.endDrag(at: CGPoint(x: 90, y: 85), isTap: false)
        suite.expect(host.annotations.count == 3 && host.annotations[0] == box
                     && host.annotations[1].id != box.id
                     && host.annotations[1].rect == CGRect(x: 70, y: 70, width: 40, height: 30)
                     && host.selectedID == host.annotations[1].id,
                     "a Shift-drag moves a selected copy just above the mark and leaves the original")
        host.undo()
        suite.expect(host.annotations.map(\.id) == [box.id, one.id],
                     "one undo removes a Shift-drag copy")

        host.beginDrag(at: CGPoint(x: 30, y: 25))
        host.continueDrag(to: CGPoint(x: 40, y: 25))
        host.endDrag(at: CGPoint(x: 40, y: 25), isTap: false)
        suite.expect(host.annotations.count == 2 && host.annotations[0].rect.minX == 20,
                     "a plain drag after a Shift-drag still moves the mark itself")

        host.selectedID = one.id
        host.duplicateSelected()
        suite.expect(host.annotations.count == 3 && host.annotations[2].tool == .counter
                     && host.annotations[2].number == 2 && host.annotations[2].rect.origin == CGPoint(x: 166, y: 166)
                     && host.selectedID == host.annotations[2].id,
                     "Duplicate places a numbered copy beside the mark and selects it")
    }

    private static func nudging(_ suite: TestSuite) {
        let host = Host(image: frame(width: 200, height: 200))
        let box = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 10, y: 10, width: 40, height: 30))
        let arrow = ScreenshotSupport.Annotation(tool: .arrow, points: [CGPoint(x: 100, y: 100),
                                                                      CGPoint(x: 150, y: 120)])
        host.annotations = [box, arrow]
        suite.expect(!host.nudgeSelected(by: CGVector(dx: 1, dy: 0), now: 0) && host.undoStack.isEmpty,
                     "an arrow key with nothing selected moves nothing and leaves the key alone")
        host.selectedID = box.id
        for tick in 0..<5 {
            host.nudgeSelected(by: ScreenshotSupport.nudgeStep(keyCode: kVK_RightArrow, shift: false)!,
                               now: Double(tick) * 0.05)
        }
        host.nudgeSelected(by: ScreenshotSupport.nudgeStep(keyCode: kVK_DownArrow, shift: true)!, now: 0.3)
        suite.expect(host.annotations[0].rect == CGRect(x: 15, y: 20, width: 40, height: 30)
                     && host.undoStack.count == 1 && host.readoutFlashes == 6,
                     "held arrows move the mark a point a press, ten with Shift, as one undo step")
        host.nudgeSelected(by: CGVector(dx: -1, dy: 0), now: 2)
        suite.expect(host.undoStack.count == 2, "a nudge after a pause starts a new undo step")
        host.duplicateSelected()
        let copy = host.selectedID
        host.nudgeSelected(by: CGVector(dx: 0, dy: -1), now: 2.1)
        suite.expect(host.undoStack.count == 4 && host.annotations.first { $0.id == copy }?.rect.minY == 35,
                     "any other edit between nudges ends the run, so the next nudge is its own step")
        host.undo()
        host.undo()
        suite.expect(host.annotations.map(\.id) == [box.id, arrow.id]
                     && host.annotations[0].rect.origin == CGPoint(x: 14, y: 20),
                     "undo walks back the nudges step by step")
        host.selectedID = arrow.id
        host.nudgeSelected(by: CGVector(dx: -10, dy: 0), now: 5)
        suite.expect(host.annotations[1].points == [CGPoint(x: 90, y: 100), CGPoint(x: 140, y: 120)],
                     "a nudge moves both ends of a line")
        let plain = GlobalShortcut(keyCode: Int64(kVK_LeftArrow), modifiers: [])
        let shifted = GlobalShortcut(keyCode: Int64(kVK_UpArrow), modifiers: [.shift])
        suite.expect(ScreenshotSupport.Tool.isReservedEditorKey(plain)
                     && ScreenshotSupport.Tool.isReservedEditorKey(shifted)
                     && ScreenshotSupport.Tool.shortcutTool(
                        keyCode: Int64(kVK_LeftArrow), modifiers: [], orderRaw: nil,
                        bindingsRaw: "rect=\(plain.storageValue)", enabled: true) == nil,
                     "arrow keys can never become tool shortcuts")
        suite.expect(ScreenshotSupport.nudgeStep(keyCode: kVK_ANSI_A, shift: false) == nil,
                     "only the four arrows nudge")
    }

    private static func constrainedDrags(_ suite: TestSuite) {
        typealias Keys = ScreenshotSupport.DragModifiers
        let host = Host(image: frame(width: 300, height: 300))
        host.tool = .rect
        host.beginDrag(at: CGPoint(x: 100, y: 100))
        host.continueDrag(to: CGPoint(x: 160, y: 140), modifiers: Keys(shift: true))
        suite.expect(host.annotations.last?.rect == CGRect(x: 100, y: 100, width: 60, height: 60),
                     "Shift squares a box while drawing")
        host.dragModifiersChanged(Keys(shift: true, option: true))
        suite.expect(host.annotations.last?.rect == CGRect(x: 40, y: 40, width: 120, height: 120),
                     "pressing Option mid-drag grows the square from the press, without a pointer move")
        host.dragModifiersChanged(Keys())
        suite.expect(host.annotations.last?.rect == CGRect(x: 100, y: 100, width: 60, height: 40),
                     "letting go of both keys frees the box again")
        host.endDrag(at: CGPoint(x: 160, y: 140), isTap: false)
        let box = host.annotations.last!

        host.tool = .arrow
        host.beginDrag(at: CGPoint(x: 20, y: 200))
        host.continueDrag(to: CGPoint(x: 120, y: 190), modifiers: Keys(shift: true))
        suite.expect(host.annotations.last?.points == [CGPoint(x: 20, y: 200), CGPoint(x: 120, y: 200)],
                     "Shift lays an arrow flat")
        host.continueDrag(to: CGPoint(x: 100, y: 285), modifiers: Keys(shift: true))
        let diagonal = host.annotations.last!.points[1]
        suite.expect(abs((diagonal.x - 20) - (diagonal.y - 200)) < 0.001 && diagonal.x > 20,
                     "Shift puts a steep drag on the 45° line")
        host.continueDrag(to: CGPoint(x: 100, y: 285))
        suite.expect(host.annotations.last?.points[1] == CGPoint(x: 100, y: 285),
                     "without Shift the arrow follows the pointer")
        host.endDrag(at: CGPoint(x: 100, y: 285), isTap: false)

        host.tool = .select
        host.selectedID = box.id
        host.beginDrag(at: CGPoint(x: 160, y: 140))
        host.continueDrag(to: CGPoint(x: 220, y: 150), modifiers: Keys(shift: true))
        suite.expect(host.annotations.first { $0.id == box.id }?.rect
                        == CGRect(x: 100, y: 100, width: 120, height: 80),
                     "Shift on a corner grip keeps the box's proportions")
        host.endDrag(at: CGPoint(x: 220, y: 150), isTap: false)

        let arrow = host.annotations.last!
        host.selectedID = arrow.id
        host.beginDrag(at: arrow.points[1])
        host.continueDrag(to: CGPoint(x: 30, y: 290), modifiers: Keys(shift: true))
        suite.expect(host.annotations.last?.points[1].x == 20,
                     "Shift on an arrow's end grip snaps it to a vertical about the other end")
        host.endDrag(at: CGPoint(x: 30, y: 290), isTap: false)

        host.selectedID = box.id
        host.beginDrag(at: CGPoint(x: 130, y: 140))
        host.continueDrag(to: CGPoint(x: 170, y: 155), modifiers: Keys(shift: true))
        suite.expect(host.annotations.first { $0.id == box.id }?.rect.origin == CGPoint(x: 140, y: 100),
                     "Shift holds a moved mark to its main axis")
        host.endDrag(at: CGPoint(x: 170, y: 155), isTap: false)

        let count = host.annotations.count
        host.beginDrag(at: CGPoint(x: 180, y: 130), copying: true)
        host.continueDrag(to: CGPoint(x: 185, y: 190), modifiers: Keys(shift: true))
        host.endDrag(at: CGPoint(x: 185, y: 190), isTap: false)
        suite.expect(host.annotations.count == count + 1
                     && host.annotations.first { $0.id == host.selectedID }?.rect.origin == CGPoint(x: 140, y: 160),
                     "a Shift-press still copies, and the copy moves along one axis")
        host.tool = .ellipse
        host.beginDrag(at: CGPoint(x: 10, y: 10), copying: true)
        host.continueDrag(to: CGPoint(x: 40, y: 20), modifiers: Keys(shift: true))
        host.endDrag(at: CGPoint(x: 40, y: 20), isTap: false)
        suite.expect(host.annotations.count == count + 2
                     && host.annotations.last?.rect == CGRect(x: 10, y: 10, width: 30, height: 30),
                     "a Shift-press off any mark draws a circle rather than copying")
    }

    private static func stayingInTheTool(_ suite: TestSuite) {
        let host = Host(image: frame(width: 300, height: 300))
        let box = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 10, y: 10, width: 60, height: 40))
        var caption = ScreenshotSupport.Annotation(tool: .text, text: "Hi")
        caption.rect = CGRect(x: 150, y: 150, width: 40, height: 20)
        host.annotations = [box, caption]
        host.tool = .arrow
        host.beginDrag(at: CGPoint(x: 10, y: 30))
        host.endDrag(at: CGPoint(x: 10, y: 30), isTap: true)
        suite.expect(host.tool == .arrow && host.selectedID == box.id && host.annotations.count == 2,
                     "clicking a mark with a drawing tool picks it and keeps the tool")
        host.beginDrag(at: CGPoint(x: 25, y: 30))
        host.continueDrag(to: CGPoint(x: 45, y: 50))
        host.endDrag(at: CGPoint(x: 45, y: 50), isTap: false)
        suite.expect(host.annotations.count == 2 && host.annotations[0].rect.origin == CGPoint(x: 30, y: 30),
                     "the picked mark moves under the drawing tool")
        host.beginDrag(at: CGPoint(x: 200, y: 50))
        host.continueDrag(to: CGPoint(x: 260, y: 90))
        host.endDrag(at: CGPoint(x: 260, y: 90), isTap: false)
        suite.expect(host.annotations.count == 3 && host.annotations[2].tool == .arrow,
                     "the next drag on empty canvas draws with the tool")

        host.commandHeld = true
        host.beginDrag(at: CGPoint(x: 55, y: 45))
        host.commandHeld = false
        host.continueDrag(to: CGPoint(x: 65, y: 55))
        host.endDrag(at: CGPoint(x: 65, y: 55), isTap: false)
        suite.expect(host.annotations.count == 3 && host.annotations[0].rect.origin == CGPoint(x: 40, y: 40)
                     && host.tool == .arrow,
                     "with Command held a drawing tool moves an unpicked mark like Select, through the release")
        host.commandHeld = true
        host.tool = .crop
        suite.expect(host.pointerTool == .crop, "Command leaves crop alone")
        host.commandHeld = false

        host.tool = .text
        host.selectedID = nil
        host.beginDrag(at: CGPoint(x: 160, y: 160))
        host.endDrag(at: CGPoint(x: 160, y: 160), isTap: true)
        suite.expect(host.tool == .text && host.editingTextID == caption.id && host.selectedID == caption.id,
                     "a text-tool click on text edits it")
        host.commitText(caption.id)
        host.beginDrag(at: CGPoint(x: 250, y: 250), afterCommittingText: true)
        host.endDrag(at: CGPoint(x: 250, y: 250), isTap: true)
        suite.expect(host.annotations.count == 3 && host.editingTextID == nil,
                     "the click that ends a text edit places no new text")
        host.beginDrag(at: CGPoint(x: 250, y: 250))
        host.endDrag(at: CGPoint(x: 250, y: 250), isTap: true)
        suite.expect(host.annotations.count == 4 && host.editingTextID == host.annotations[3].id,
                     "the next click places new text")
    }

    private static func rememberingToolStyles(_ suite: TestSuite) {
        let host = Host(image: frame(width: 300, height: 300))
        host.tool = .highlight
        let highlight = (host.color, host.stroke)
        host.tool = .redact
        let redact = host.color
        host.tool = .arrow
        suite.expect(highlight == (.yellow, .medium) && redact == .black && host.color == .red,
                     "a highlighter starts yellow, a redaction black and other tools red")
        host.color = .blue
        host.stroke = .large
        host.tool = .rect
        let rect = (host.color, host.stroke)
        host.tool = .arrow
        suite.expect(rect == (.red, .medium) && host.color == .blue && host.stroke == .large,
                     "with nothing picked, a colour and thickness become the tool's own, shown again on return")

        let box = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 10, y: 10, width: 60, height: 40),
                                               color: .green, stroke: .small)
        var label = ScreenshotSupport.Annotation(tool: .text, text: "Hi", textSize: 48)
        label.rect = CGRect(x: 200, y: 20, width: 40, height: 20)
        host.annotations = [box, label]
        host.beginDrag(at: CGPoint(x: 10, y: 30))
        host.endDrag(at: CGPoint(x: 10, y: 30), isTap: true)
        let shown = (host.color, host.stroke)
        host.beginDrag(at: CGPoint(x: 120, y: 150))
        host.continueDrag(to: CGPoint(x: 180, y: 200))
        host.endDrag(at: CGPoint(x: 180, y: 200), isTap: false)
        let drawn = host.annotations.last!
        suite.expect(shown == (.green, .small) && drawn.tool == .arrow
                     && drawn.color == .blue && drawn.stroke == .large
                     && host.toolStyles[.rect].color == .red,
                     "picking a mark shows its style without changing what the tool draws next")

        host.tool = .select
        host.beginDrag(at: CGPoint(x: 30, y: 30))
        host.endDrag(at: CGPoint(x: 30, y: 30), isTap: true)
        host.color = .purple
        suite.expect(host.annotations[0].color == .purple && host.toolStyles[.rect].color == .purple
                     && host.toolStyles[.arrow].color == .blue && host.undoStack.count == 2,
                     "a colour chosen for a picked mark edits it and becomes its tool's own")
        host.beginDrag(at: CGPoint(x: 210, y: 30))
        host.endDrag(at: CGPoint(x: 210, y: 30), isTap: true)
        let pickedSize = host.textSize
        host.commitText(label.id)
        host.selectedID = nil
        host.tool = .text
        suite.expect(pickedSize == 48 && host.textSize == 24 && host.toolStyles.textSize == 24,
                     "picking a large caption leaves the text tool's own size alone")

        var styles = ScreenshotSupport.ToolStyles(fallback: .init(color: .orange, stroke: .small))
        styles[.line] = .init(color: .white, stroke: .large)
        var restored = ScreenshotSupport.ToolStyles(fallback: .init(color: .orange, stroke: .small))
        restored.decodeLooks(styles.encodedLooks())
        var damaged = restored
        damaged.decodeLooks(#"{"line":{"color":"teal","stroke":"large"},"wand":{"color":"red","stroke":"small"}}"#)
        suite.expect(restored == styles && restored[.highlight].color == .yellow
                     && restored[.ellipse] == .init(color: .orange, stroke: .small)
                     && damaged[.line] == .init(color: .orange, stroke: .small),
                     "each tool's look is remembered, and an unreadable entry falls back to the tool's default")
    }

    private static func undoingTheLook(_ suite: TestSuite) {
        let host = Host(image: frame(width: 200, height: 200))
        let box = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 10, y: 10, width: 40, height: 30))
        host.annotations = [box]
        host.markExported()
        let original = host.canvasLook
        host.selectedID = box.id
        host.annotationShadowsEnabled = true
        var backdrop = host.backdropStyle
        backdrop.kind = .preset
        backdrop.presetID = ScreenshotSupport.BackdropID.allCases.first?.rawValue
        host.backdropStyle = backdrop
        suite.expect(host.undoStack.count == 2 && host.isDirty,
                     "turning on shadows and picking a backdrop are an undo step each")

        host.sliderEditingChanged(true)
        for padding in stride(from: 0.1, through: 0.9, by: 0.2) { host.backdropStyle.padding = padding }
        host.sliderEditingChanged(false)
        host.backdropStyle.padding = 0.2
        suite.expect(host.undoStack.count == 4, "one slider drag is one undo step, and the next drag another")
        host.watermarkStyle.kind = .text
        host.watermarkStyle.text = "D"
        host.watermarkStyle.text = "Dr"
        host.watermarkStyle.text = "Draft"
        host.spotlightDimStrength = 0.6
        host.spotlightDimStrength = 0.65
        suite.expect(host.undoStack.count == 7,
                     "typing a watermark joins one step after choosing it, and a run of dim changes another")

        host.undo()
        host.undo()
        suite.expect(host.watermarkStyle.text.isEmpty && host.watermarkStyle.kind == .text
                     && host.spotlightDimStrength == 0.5 && host.selectedID == box.id,
                     "undo puts the look back step by step and keeps the picked mark picked")
        for _ in 0..<5 { host.undo() }
        suite.expect(host.canvasLook == original && !host.isDirty && host.undoStack.isEmpty
                     && host.selectedID == box.id,
                     "undoing every change returns to the exported look, clean")
        host.redo()
        host.redo()
        suite.expect(host.annotationShadowsEnabled && host.backdropStyle == backdrop && host.redoStack.count == 5,
                     "redo brings the look back")

        host.nudgeSelected(by: CGVector(dx: 5, dy: 0), now: 100)
        host.undo()
        suite.expect(host.selectedID == box.id && host.annotations[0].rect.minX == 10,
                     "undoing a nudge keeps the mark it moved picked")
        let look = ScreenshotSupport.CanvasLook(backdrop: .init(), watermark: .init(), shadows: false,
                                                spotlightDim: 0.5)
        var padded = look
        padded.backdrop.padding = 0.9
        var both = padded
        both.shadows = true
        var preset = look
        preset.backdrop.presetID = "x"
        suite.expect(ScreenshotSupport.lookUndoRun(from: look, to: padded) == "backdrop.padding"
                     && ScreenshotSupport.lookUndoRun(from: look, to: both) == nil
                     && ScreenshotSupport.lookUndoRun(from: look, to: preset) == nil,
                     "only a single value moved by a slider, a colour well or typing joins a run")
    }

    private static func styledCaptions(_ suite: TestSuite) {
        let host = Host(image: frame(width: 400, height: 300))
        host.tool = .text
        host.beginDrag(at: CGPoint(x: 20, y: 20))
        host.endDrag(at: CGPoint(x: 20, y: 20), isTap: true)
        guard let id = host.editingTextID else {
            suite.expect(false, "the text tool opens a caption")
            return
        }
        host.editingText = "First line\nSecond line\n"
        host.commitText(id)
        let oneLine = ScreenshotRenderer.textBounds("First line", at: .zero, textSize: 24, scale: 1)
        let caption = host.annotations[0]
        suite.expect(caption.text == "First line\nSecond line"
                     && caption.rect.height > oneLine.height * 1.8 && caption.rect.height < oneLine.height * 2.2,
                     "a caption keeps its new lines, and its box holds every line")

        host.beginDrag(at: CGPoint(x: 30, y: 30))
        host.endDrag(at: CGPoint(x: 30, y: 30), isTap: true)
        host.commitText(id)
        host.textStyle = .pill
        let pill = host.annotations[0]
        suite.expect(pill.textStyle == .pill && pill.rect.width > caption.rect.width
                     && pill.rect.height > caption.rect.height && pill.rect.origin == caption.rect.origin
                     && host.toolStyles.textStyle == .pill && host.undoStack.count == 2,
                     "a picked caption takes a block, which grows its box, and the text tool keeps the style")
        host.selectedID = nil
        host.beginDrag(at: CGPoint(x: 20, y: 200))
        host.endDrag(at: CGPoint(x: 20, y: 200), isTap: true)
        suite.expect(host.annotations.last?.textStyle == .pill && host.textStyle == .pill,
                     "the next caption starts in the remembered style")
        host.undo()
        suite.expect(host.annotations.first?.textStyle == .plain && host.annotations.first?.copy().textStyle == .plain,
                     "undo takes the style back")

        var block = ScreenshotSupport.Annotation(tool: .text, text: "Hi", color: .blue, textSize: 40,
                                                 textStyle: .pill)
        block.rect = ScreenshotRenderer.textBounds("Hi", at: CGPoint(x: 10, y: 10), textSize: 40, scale: 1,
                                                   style: .pill)
        var outlined = block
        outlined.textStyle = .outline
        outlined.rect = ScreenshotRenderer.textBounds("Hi", at: CGPoint(x: 10, y: 120), textSize: 40, scale: 1,
                                                      style: .outline)
        let context = CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: 0, y: 200)
        context.scaleBy(x: 1, y: -1)
        ScreenshotRenderer.drawAnnotations([block, outlined], in: context, blurSources: .none,
                                           imageSize: CGSize(width: 200, height: 200), scale: 1,
                                           annotationShadowsEnabled: false)
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int, Int) {
            let offset = y * context.bytesPerRow + x * 4
            return (Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2]), Int(pixels[offset + 3]))
        }
        let inBlock = pixel(Int(block.rect.minX) + 6, Int(block.rect.midY))
        let blankBeside = pixel(Int(outlined.rect.maxX) + 10, Int(outlined.rect.midY))
        var outlineDark = false, outlineWhite = false
        for x in Int(outlined.rect.minX)..<Int(outlined.rect.maxX) {
            let (r, g, b, a) = pixel(x, Int(outlined.rect.midY))
            if a > 200, r < 60, g < 60, b < 60 { outlineDark = true }
            if a > 200, r > 230, g > 230, b > 230 { outlineWhite = true }
        }
        suite.expect(inBlock.3 == 255 && inBlock.2 > 200 && inBlock.0 < 40 && blankBeside.3 == 0
                     && outlineDark && outlineWhite,
                     "a block caption paints its colour behind the letters, an outline one white letters edged dark")
    }

    private static func pickingSeveral(_ suite: TestSuite) {
        let host = Host(image: frame(width: 400, height: 400))
        let box = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 10, y: 10, width: 60, height: 40))
        let arrow = ScreenshotSupport.Annotation(tool: .arrow, points: [CGPoint(x: 100, y: 100),
                                                                      CGPoint(x: 160, y: 100)], color: .blue)
        var label = ScreenshotSupport.Annotation(tool: .text, text: "Hi", textSize: 30)
        label.rect = CGRect(x: 200, y: 200, width: 40, height: 20)
        let one = ScreenshotSupport.Annotation(tool: .counter, rect: CGRect(x: 300, y: 300, width: 0, height: 0),
                                               number: 1)
        let two = ScreenshotSupport.Annotation(tool: .counter, rect: CGRect(x: 350, y: 350, width: 0, height: 0),
                                               number: 2)
        host.annotations = [box, arrow, label, one, two]
        func mark(_ id: UUID) -> ScreenshotSupport.Annotation? { host.annotations.first { $0.id == id } }
        func click(_ point: CGPoint, shift: Bool = false) {
            host.beginDrag(at: point, copying: shift)
            host.endDrag(at: point, isTap: true)
        }
        func drag(_ from: CGPoint, _ to: CGPoint, shift: Bool = false) {
            host.beginDrag(at: from, copying: shift)
            host.continueDrag(to: to)
            host.endDrag(at: to, isTap: false)
        }

        host.beginDrag(at: CGPoint(x: 1, y: 1))
        host.continueDrag(to: CGPoint(x: 170, y: 120))
        let marqueeShown = host.marqueeRect == CGRect(x: 1, y: 1, width: 169, height: 119)
        host.endDrag(at: CGPoint(x: 170, y: 120), isTap: false)
        suite.expect(marqueeShown && host.marqueeRect == nil && host.selectedIDs == [box.id, arrow.id]
                     && host.selectedID == arrow.id && host.undoStack.isEmpty,
                     "a drag on empty canvas draws a marquee that picks every mark it touches")
        click(CGPoint(x: 220, y: 210), shift: true)
        let added = host.selectedIDs
        click(CGPoint(x: 40, y: 30), shift: true)
        suite.expect(added == [box.id, arrow.id, label.id] && host.selectedIDs == [arrow.id, label.id]
                     && host.editingTextID == nil,
                     "a Shift-click adds a mark to the picked ones or drops it")

        drag(CGPoint(x: 130, y: 100), CGPoint(x: 140, y: 110))
        suite.expect(mark(arrow.id)?.points == [CGPoint(x: 110, y: 110), CGPoint(x: 170, y: 110)]
                     && mark(label.id)?.rect.origin == CGPoint(x: 210, y: 210)
                     && mark(box.id)?.rect.origin == CGPoint(x: 10, y: 10)
                     && host.undoStack.count == 1 && host.selectedIDs == [arrow.id, label.id],
                     "dragging one picked mark moves the whole group as one undo step")
        host.nudgeSelected(by: CGVector(dx: 1, dy: 0), now: 50)
        suite.expect(mark(arrow.id)?.points[0] == CGPoint(x: 111, y: 110)
                     && mark(label.id)?.rect.minX == 211 && host.undoStack.count == 2,
                     "an arrow key nudges the whole group")
        host.color = .green
        suite.expect(mark(arrow.id)?.color == .green && mark(label.id)?.color == .green
                     && mark(label.id)?.textSize == 30 && mark(box.id)?.color == .red
                     && host.undoStack.count == 3,
                     "a colour reaches every picked mark in one step and leaves the rest of their style alone")

        drag(CGPoint(x: 231, y: 220), CGPoint(x: 231, y: 260), shift: true)
        let copies = host.selectedIDs
        suite.expect(host.annotations.count == 7 && copies.count == 2 && copies.isDisjoint(with: [arrow.id, label.id])
                     && mark(label.id)?.rect.minY == 210 && mark(arrow.id)?.points[0].y == 110
                     && host.annotations.filter { copies.contains($0.id) }.map(\.bounds.minY) == [150, 250]
                     && host.undoStack.count == 4,
                     "a Shift-drag on a picked mark copies the whole group and moves the copies")
        host.deleteSelected()
        suite.expect(host.annotations.map(\.id) == [box.id, arrow.id, label.id, one.id, two.id]
                     && host.selectedIDs.isEmpty && host.undoStack.count == 5,
                     "Delete removes every picked mark as one step")

        host.selectAll()
        suite.expect(host.selectedIDs.count == 5, "⌘A picks every mark")
        host.duplicateSelected()
        suite.expect(host.annotations.count == 10 && host.selectedIDs.count == 5
                     && host.annotations.filter { $0.tool == .counter }.map(\.number) == [1, 2, 3, 4]
                     && host.undoStack.count == 6,
                     "Duplicate copies the whole group in one step and counters number on")
        host.undo()
        host.selectAll()
        click(CGPoint(x: 40, y: 30))
        suite.expect(host.selectedIDs == [box.id] && host.selectedID == box.id,
                     "a plain click on one picked mark picks it alone")
        drag(CGPoint(x: 300, y: 300), CGPoint(x: 320, y: 300), shift: true)
        suite.expect(host.annotations.count == 6 && host.selectedIDs.count == 1
                     && !host.selectedIDs.contains(one.id) && mark(box.id)?.rect.minX == 10
                     && host.annotations.filter { $0.tool == .counter }.map(\.number) == [1, 2, 3],
                     "a Shift-drag on an unpicked mark copies just that mark")
        host.undo()

        drag(CGPoint(x: 1, y: 1), CGPoint(x: 180, y: 120))
        host.copySelectedMark()
        suite.expect(host.pasteCopiedMark(at: CGPoint(x: 300, y: 100)) && host.annotations.count == 7
                     && host.selectedIDs.count == 2 && host.selectedIDs.isDisjoint(with: [box.id, arrow.id]),
                     "copied marks paste together and are picked")
        host.undo()
        drag(CGPoint(x: 1, y: 1), CGPoint(x: 180, y: 120))
        host.nudgeSelected(by: CGVector(dx: 0, dy: 1), now: 200)
        host.undo()
        suite.expect(host.selectedIDs == [box.id, arrow.id], "undo keeps a picked group picked")

        host.selectedID = nil
        host.tool = .rect
        host.commandHeld = true
        drag(CGPoint(x: 1, y: 1), CGPoint(x: 80, y: 60))
        host.commandHeld = false
        suite.expect(host.selectedIDs == [box.id] && host.annotations.count == 5 && host.tool == .rect,
                     "with Command held a drawing tool draws a marquee instead of a shape")
        suite.expect(host.marks(touching: CGRect(x: 120, y: 100, width: 10, height: 20)).contains(arrow.id)
                     && !host.marks(touching: CGRect(x: 100, y: 115, width: 60, height: 20)).contains(arrow.id),
                     "a marquee picks a line it crosses and not one it only boxes")
    }

    private static func closingWithInlineText(_ suite: TestSuite) {
        let model = Host(image: frame(width: 240, height: 100))
        model.markExported()
        model.tool = .text
        let controller = CloseController(model: model)
        let window = CloseController.NSWindow()
        typealias Alert = CloseController.NSAlert
        Alert.response = .alertSecondButtonReturn
        Alert.shown = 0
        func tapText() {
            let point = CGPoint(x: 20, y: 20)
            model.beginDrag(at: point)
            model.endDrag(at: point, isTap: true)
        }

        tapText()
        guard let emptyID = model.editingTextID else {
            suite.expect(false, "the text tool opens an inline draft")
            return
        }
        for blank in ["", " \t\n"] {
            model.editingText = blank
            suite.expect(controller.windowShouldClose(window) && Alert.shown == 0,
                         "an empty or whitespace-only first caption closes without a discard prompt")
            suite.expect(!model.canUndo && !model.canRedo, "a blank first caption has no history action")
        }
        model.commitText(emptyID)
        suite.expect(model.annotations.isEmpty && !model.canUndo && !model.isDirty,
                     "submitting the empty caption leaves the capture and its history clean")

        tapText()
        guard let id = model.editingTextID else {
            suite.expect(false, "the text tool can start a new caption after an empty one")
            return
        }
        model.editingText = "First"
        suite.expect(!controller.windowShouldClose(window) && Alert.shown == 1
                     && model.editingTextID == id && model.editingText == "First"
                     && model.annotations.first?.text == "" && model.undoStack.isEmpty && !model.isDirty,
                     "canceling red-button close preserves the first unsubmitted caption for further typing")
        model.editingText += " caption "
        suite.expect(model.canUndo && !model.canRedo, "Undo is available before the first caption is submitted")
        model.commitText(id)
        suite.expect(model.annotations.map(\.text) == ["First caption"] && model.undoStack.count == 1,
                     "submitting after cancel keeps the continued caption as one edit")
        model.undo()
        suite.expect(model.annotations.isEmpty && !model.canUndo && !model.isDirty,
                     "undoing the caption returns to the original clean capture")
        tapText()
        guard let secondID = model.editingTextID else {
            suite.expect(false, "another caption can be started after undo")
            return
        }
        model.editingText = "Replacement"
        suite.expect(model.canUndo && !model.canRedo, "a pending replacement can be undone and would discard redo")
        model.editingText = "  "
        suite.expect(!model.canUndo && model.canRedo, "clearing the replacement preserves redo")
        model.commitText(secondID)
        model.redo()
        suite.expect(model.annotations.map(\.text) == ["First caption"] && model.isDirty
                     && !controller.windowShouldClose(window) && Alert.shown == 2,
                     "redo restores the completed caption and ordinary unsaved changes still prompt")

        model.markExported()
        tapText()
        suite.expect(model.editingTextID == id && model.editingText == "First caption"
                     && controller.windowShouldClose(window) && Alert.shown == 2,
                     "reopening an exported caption loads its text and closes without a discard prompt")
        model.editingText = ""
        Alert.response = .alertFirstButtonReturn
        suite.expect(controller.windowShouldClose(window) && Alert.shown == 3
                     && model.annotations.first?.text == "First caption",
                     "confirming discard allows closing with a pending deletion of an exported caption")
    }

    /// A frame of `width`×`height` from a plain context, cheap to fill.
    /// A picture whose every pixel says where it is: red counts columns
    /// and green counts rows, from the top left.
    private static func coordinates(width: Int, height: Int) -> CGImage {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<height {
            for x in 0..<width {
                bitmap.setColor(NSColor(deviceRed: CGFloat(x) / 255, green: CGFloat(y) / 255, blue: 0, alpha: 1),
                                atX: x, y: y)
            }
        }
        return bitmap.cgImage!
    }

    private static func pixelSelectionShapes(_ suite: TestSuite) {
        typealias Selection = ScreenshotPixelSelection
        let size = CGSize(width: 100, height: 80)
        let box = Selection(rect: CGRect(x: 10.4, y: 9.6, width: 30.2, height: 20), in: size)!
        suite.expect(box.cells == [CGRect(x: 10, y: 10, width: 31, height: 20)] && box.isRectangle
                     && box.outline.count == 4,
                     "a drawn rectangle lands on whole pixels and outlines its four sides")
        suite.expect(Selection(rect: CGRect(x: -20, y: 70, width: 50, height: 40), in: size)?.cells
                     == [CGRect(x: 0, y: 70, width: 30, height: 10)],
                     "a rectangle drawn past the edge keeps only its part on the capture")
        suite.expect(Selection(rect: CGRect(x: 120, y: 10, width: 10, height: 10), in: size) == nil
                     && Selection(rect: CGRect(x: 10, y: 10, width: 0.2, height: 30), in: size) == nil,
                     "a rectangle off the capture or thinner than a pixel selects nothing")
        let joined = Selection.combining(box, with: CGRect(x: 30, y: 20, width: 30, height: 30),
                                         subtracting: false, in: size)!
        suite.expect(!joined.isRectangle && joined.boundingBox == CGRect(x: 10, y: 10, width: 50, height: 40)
                     && joined.contains(CGPoint(x: 12, y: 12)) && joined.contains(CGPoint(x: 55, y: 45))
                     && !joined.contains(CGPoint(x: 55, y: 12)) && joined.outline.count == 8,
                     "Shift adds a rectangle: one shape with an L-shaped edge of eight sides")
        let holed = Selection.combining(box, with: CGRect(x: 20, y: 15, width: 10, height: 10),
                                        subtracting: true, in: size)!
        suite.expect(!holed.contains(CGPoint(x: 25, y: 20)) && holed.contains(CGPoint(x: 12, y: 12))
                     && holed.outline.count == 8 && holed.boundingBox == box.boundingBox,
                     "Option takes a hole out, outlined inside and out")
        suite.expect(Selection.combining(box, with: CGRect(x: 0, y: 0, width: 100, height: 80),
                                         subtracting: true, in: size) == nil
                     && Selection.combining(nil, with: box.boundingBox, subtracting: true, in: size) == nil,
                     "taking away everything leaves no selection")
        let inverted = box.inverting()!
        suite.expect(inverted.contains(CGPoint(x: 2, y: 2)) && !inverted.contains(CGPoint(x: 20, y: 20))
                     && inverted.boundingBox == CGRect(origin: .zero, size: size)
                     && inverted.inverting()?.cells == box.cells,
                     "inverting selects the rest of the capture, and twice gives the selection back")
        suite.expect(Selection.all(in: size)?.inverting() == nil,
                     "inverting the whole capture leaves nothing selected")
        suite.expect(joined.covers(CGRect(x: 12, y: 12, width: 5, height: 5))
                     && !joined.covers(CGRect(x: 35, y: 5, width: 10, height: 10)),
                     "coverage asks for every pixel of the box")
    }

    private static func selectingPixels(_ suite: TestSuite) {
        let host = Host(image: coordinates(width: 100, height: 80))
        host.tool = .marquee
        host.beginDrag(at: CGPoint(x: 10, y: 10))
        host.continueDrag(to: CGPoint(x: 40, y: 20), modifiers: ScreenshotSupport.DragModifiers(shift: true))
        suite.expect(host.pixelSelection?.cells == [CGRect(x: 10, y: 10, width: 30, height: 30)],
                     "Shift squares the selection while it is drawn")
        host.continueDrag(to: CGPoint(x: 40, y: 30))
        host.endDrag(at: CGPoint(x: 40, y: 30), isTap: false)
        suite.expect(host.pixelSelection?.cells == [CGRect(x: 10, y: 10, width: 30, height: 20)]
                     && host.undoStack.isEmpty && !host.isDirty,
                     "a drag selects pixels without an undo step")
        host.beginDrag(at: CGPoint(x: 30, y: 25), copying: true)
        host.continueDrag(to: CGPoint(x: 60, y: 50))
        host.endDrag(at: CGPoint(x: 60, y: 50), isTap: false)
        suite.expect(host.pixelSelection?.boundingBox == CGRect(x: 10, y: 10, width: 50, height: 40),
                     "a Shift-drag adds to the selection")
        host.beginDrag(at: CGPoint(x: 12, y: 12), subtracting: true)
        host.continueDrag(to: CGPoint(x: 20, y: 20))
        host.endDrag(at: CGPoint(x: 20, y: 20), isTap: false)
        suite.expect(host.pixelSelection?.contains(CGPoint(x: 15, y: 15)) == false
                     && host.pixelSelection?.contains(CGPoint(x: 25, y: 15)) == true,
                     "an Option-drag takes from the selection, even starting inside it")
        let before = host.pixelSelection
        host.beginDrag(at: CGPoint(x: 90, y: 5), copying: true)
        host.endDrag(at: CGPoint(x: 90, y: 5), isTap: true)
        suite.expect(host.pixelSelection == before, "a Shift-click leaves the selection as it was")
        host.beginDrag(at: CGPoint(x: 25, y: 15))
        host.endDrag(at: CGPoint(x: 25, y: 15), isTap: true)
        suite.expect(host.pixelSelection == before, "a click inside the selection keeps it")
        host.beginDrag(at: CGPoint(x: 90, y: 5))
        host.endDrag(at: CGPoint(x: 90, y: 5), isTap: true)
        suite.expect(host.pixelSelection == nil, "a click outside the selection clears it")

        host.selectAllPixels()
        suite.expect(host.pixelSelection?.cells == [CGRect(x: 0, y: 0, width: 100, height: 80)],
                     "Select All with the selection tool selects every pixel")
        host.invertPixelSelection()
        suite.expect(host.pixelSelection == nil, "inverting everything selects nothing")
        host.invertPixelSelection()
        suite.expect(host.pixelSelection?.boundingBox == CGRect(x: 0, y: 0, width: 100, height: 80),
                     "inverting with nothing selected selects the whole capture")
        host.tool = .arrow
        suite.expect(host.pixelSelection == nil, "leaving the selection tool drops the selection")
    }

    private static func editingSelectedPixels(_ suite: TestSuite) {
        typealias Canvas = ScreenshotCanvasSupportTests
        let base = coordinates(width: 100, height: 80)
        let host = Host(image: base)
        host.tool = .marquee
        host.beginDrag(at: CGPoint(x: 10, y: 20))
        host.continueDrag(to: CGPoint(x: 40, y: 50))
        host.endDrag(at: CGPoint(x: 40, y: 50), isTap: false)
        let copied = host.selectedPixels()
        suite.expect(copied?.rect == CGRect(x: 10, y: 20, width: 30, height: 30)
                     && copied.map { Canvas.pixel($0.image, x: 0, y: 0) } == [10, 20, 0, 255]
                     && copied.map { Canvas.pixel($0.image, x: 29, y: 29) } == [39, 49, 0, 255],
                     "copying takes exactly the selected pixels")
        let holed = ScreenshotPixelSelection.combining(host.pixelSelection, with: CGRect(x: 20, y: 30, width: 10, height: 10),
                                                       subtracting: true, in: host.imageSize)
        if let shaped = holed?.copy(of: base) {
            suite.expect(Canvas.pixel(shaped, x: 15, y: 15)[3] == 0 && Canvas.pixel(shaped, x: 2, y: 2)[3] == 255,
                         "pixels outside the selection's shape copy as transparent")
        } else {
            suite.expect(false, "a selection with a hole copies")
        }

        // A mark wholly inside goes with the pixels; one reaching out stays.
        let inside = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 15, y: 25, width: 10, height: 10))
        let across = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 30, y: 30, width: 30, height: 10))
        host.annotations = [inside, across]
        suite.expect(host.erasePixelSelection(), "Delete clears a selection")
        suite.expect(Canvas.pixel(host.baseImage, x: 20, y: 30)[3] == 0
                     && Canvas.pixel(host.baseImage, x: 50, y: 30) == [50, 30, 0, 255]
                     && host.annotations.map(\.id) == [across.id] && host.undoStack.count == 1
                     && host.pixelSelection != nil,
                     "Delete makes the selected pixels transparent and drops marks inside, in one undo step")
        host.undo()
        suite.expect(host.baseImage === base && host.annotations.count == 2,
                     "undo brings the cleared pixels and marks back")

        // ⌘D lifts a copy into a layer in place; the capture is untouched.
        host.annotations = []
        suite.expect(host.liftPixelSelection(cutting: false), "Duplicate lifts the selection")
        let lifted = host.annotations.last
        suite.expect(host.baseImage === base && lifted?.tool == .image
                     && lifted?.rect == CGRect(x: 10, y: 20, width: 30, height: 30)
                     && host.selectedID == lifted?.id && host.pixelSelection == nil
                     && host.tool == .marquee && host.undoStack.count == 1,
                     "Duplicate puts the pixels in a picked layer in place, one undo step, in the same tool")
        host.undo()

        // A drag inside the selection cuts the pixels and carries them.
        host.beginDrag(at: CGPoint(x: 0, y: 0))
        host.continueDrag(to: CGPoint(x: 30, y: 30))
        host.endDrag(at: CGPoint(x: 30, y: 30), isTap: false)
        host.beginDrag(at: CGPoint(x: 10, y: 10))
        host.continueDrag(to: CGPoint(x: 50, y: 40))
        host.continueDrag(to: CGPoint(x: 60, y: 45))
        host.endDrag(at: CGPoint(x: 60, y: 45), isTap: false)
        let moved = host.annotations.last
        suite.expect(moved?.tool == .image && moved?.rect == CGRect(x: 50, y: 35, width: 30, height: 30)
                     && Canvas.pixel(host.baseImage, x: 5, y: 5)[3] == 0
                     && host.undoStack.count == 1 && host.tool == .marquee,
                     "dragging a selection moves its pixels and leaves transparency, as one undo step")
        host.undo()
        suite.expect(host.baseImage === base && host.annotations.isEmpty, "one undo puts a moved selection back")

        // Paste puts copied pixels back where they came from.
        host.clearPixelSelection()
        host.beginDrag(at: CGPoint(x: 10, y: 20))
        host.continueDrag(to: CGPoint(x: 40, y: 50))
        host.endDrag(at: CGPoint(x: 40, y: 50), isTap: false)
        guard let pixels = host.selectedPixels() else {
            suite.expect(false, "the selection copies")
            return
        }
        host.rememberCopiedPixels(pixels.image, rect: pixels.rect, changeCount: NSPasteboard.general.changeCount)
        suite.expect(host.hasCopiedPixels && !host.hasCopiedMark, "copied pixels replace copied marks")
        suite.expect(host.pasteCopiedPixels()
                     && host.annotations.last?.rect == CGRect(x: 26, y: 36, width: 30, height: 30),
                     "pasting a copy beside its untouched original lands a step aside")
        suite.expect(host.erasePixelSelection() == false && host.pixelSelection == nil,
                     "a paste replaces the selection with the pasted layer")
        host.undo()
        host.beginDrag(at: CGPoint(x: 10, y: 20))
        host.continueDrag(to: CGPoint(x: 40, y: 50))
        host.endDrag(at: CGPoint(x: 40, y: 50), isTap: false)
        _ = host.erasePixelSelection()
        suite.expect(host.pasteCopiedPixels()
                     && host.annotations.last?.rect == CGRect(x: 10, y: 20, width: 30, height: 30),
                     "after a cut the paste lands exactly where the pixels were")
        suite.expect(host.pasteCopiedPixels()
                     && host.annotations.last?.rect == CGRect(x: 26, y: 36, width: 30, height: 30),
                     "pasting again steps aside from the first paste")
        while host.canUndo { host.undo() }

        // ⌘K crops to the selection; outside an uneven shape turns clear.
        host.beginDrag(at: CGPoint(x: 10, y: 20))
        host.continueDrag(to: CGPoint(x: 40, y: 50))
        host.endDrag(at: CGPoint(x: 40, y: 50), isTap: false)
        let mark = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 20, y: 30, width: 5, height: 5))
        host.annotations = [mark]
        suite.expect(host.cropToPixelSelection() && host.imageSize == CGSize(width: 30, height: 30)
                     && Canvas.pixel(host.baseImage, x: 0, y: 0) == [10, 20, 0, 255]
                     && host.annotations.first?.rect.origin == CGPoint(x: 10, y: 10)
                     && host.pixelSelection == nil && host.tool == .marquee,
                     "Crop to Selection crops to the selection, moving marks with it")
        host.undo()
        suite.expect(host.baseImage === base && host.annotations.first?.rect.origin == CGPoint(x: 20, y: 30),
                     "undo restores the uncropped capture")
        host.beginDrag(at: CGPoint(x: 10, y: 20))
        host.continueDrag(to: CGPoint(x: 40, y: 50))
        host.endDrag(at: CGPoint(x: 40, y: 50), isTap: false)
        host.beginDrag(at: CGPoint(x: 30, y: 40), copying: true)
        host.continueDrag(to: CGPoint(x: 60, y: 70))
        host.endDrag(at: CGPoint(x: 60, y: 70), isTap: false)
        suite.expect(host.cropToPixelSelection() && host.imageSize == CGSize(width: 50, height: 50)
                     && Canvas.pixel(host.baseImage, x: 45, y: 5)[3] == 0
                     && Canvas.pixel(host.baseImage, x: 5, y: 5) == [15, 25, 0, 255],
                     "cropping to an uneven selection leaves the rest of its box transparent")
    }

    private static func frame(width: Int, height: Int) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height,
                                bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.setFillColor(NSColor(deviceRed: 0.2, green: 0.4, blue: 0.6, alpha: 1).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// Older entries go once the history's pixels pass the memory budget, so
    /// a few full 5K frames cannot pile up, while an annotation-only session
    /// keeps the step limit because it holds a single capture.
    private static func historyStopsByBytes(_ suite: TestSuite) {
        let originalBudget = Host.undoByteBudget
        defer { Host.undoByteBudget = originalBudget }
        let host = Host(image: ScreenshotCanvasSupportTests.image(width: 40, height: 40))
        let pasted = ScreenshotCanvasSupportTests.image(width: 4, height: 4)
        for _ in 0..<(Host.undoLimit + 3) { _ = host.pasteImage(pasted) }
        suite.expect(host.undoStack.count == Host.undoLimit,
                     "states sharing one capture stay bounded by steps, not bytes")

        let frames = (0..<6).map { _ in frame(width: 128, height: 128) }
        let frameBytes = frames[0].bytesPerRow * frames[0].height
        Host.undoByteBudget = frameBytes * 4 + 4096
        let big = Host(image: frames[0])
        for image in frames {
            big.baseImage = image
            _ = big.pasteImage(pasted)
            big.annotations = []
        }
        suite.expect(big.undoStack.count == 4 && big.undoStack.first?.image === frames[2],
                     "only recent distinct frames fit the undo pixel budget")

        let layers = Host(image: pasted)
        for image in frames {
            _ = layers.pasteImage(image)
            _ = layers.pasteImage(pasted)
            layers.annotations.removeAll()
        }
        let retained = Set(layers.undoStack.flatMap { state in
            state.annotations.compactMap { $0.imageAsset.map { ObjectIdentifier($0.image) } }
        })
        suite.expect(retained.count == 4 && !retained.contains(ObjectIdentifier(frames[0])),
                     "images retained only by pasted annotations share the history budget")

        guard let padded = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 16,
                                     bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGBitmapInfo.byteOrder16Little.rawValue
                                         | CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
        else {
            suite.expect(false, "the padded 16-bit image fixture exists")
            return
        }
        Host.undoByteBudget = padded.bytesPerRow * padded.height + 1024
        let depth = Host(image: pasted)
        _ = depth.pasteImage(padded)
        _ = depth.pasteImage(pasted)
        depth.annotations.removeAll()
        depth.baseImage = frame(width: 32, height: 32)
        _ = depth.pasteImage(pasted)
        suite.expect(depth.undoStack.allSatisfy { state in
            !state.annotations.contains { $0.imageAsset?.image === padded }
        }, "a high-depth image is charged its actual row stride")

        Host.undoByteBudget = frameBytes * 2 + 512
        let mixed = Host(image: frames[5])
        mixed.undoStack = frames.prefix(2).map { ($0, [], mixed.canvasLook) }
        mixed.redoStack = [(frames[3], [], mixed.canvasLook)]
        mixed.undo()
        suite.expect(mixed.undoStack.count + mixed.redoStack.count == 2
                     && mixed.redoStack.last?.image === frames[5],
                     "undo budgets both stacks and keeps the immediate redo")
        mixed.redo()
        suite.expect(mixed.baseImage === frames[5],
                     "the retained redo returns to the previous frame")

        let click = Host(image: frames[1])
        click.undoStack = [(frames[0], [], click.canvasLook)]
        click.redoStack = [(frames[2], [], click.canvasLook)]
        let existing = ScreenshotSupport.Annotation(tool: .rect, rect: CGRect(x: 5, y: 5, width: 24, height: 24))
        let start = CGPoint(x: 60, y: 60)
        let end = CGPoint(x: 95, y: 110)
        click.tool = .rect
        click.annotations = [existing]
        click.selectedID = existing.id
        click.beginDrag(at: start)
        click.endDrag(at: start, isTap: true)
        suite.expect(click.annotations.map(\.id) == [existing.id] && click.selectedID == nil
                     && click.draftID == nil && click.undoStack.count == 1 && click.redoStack.count == 1,
                     "a tap without a drawing drops the draft and preserves undo and redo")

        click.selectedID = existing.id
        click.beginDrag(at: start)
        let drawing = click.draftID
        suite.expect(drawing != nil && click.annotations.last?.id == drawing && click.selectedID == nil,
                     "pressing to draw clears the previous selection and leaves the new shape unselected")
        click.continueDrag(to: end)
        suite.expect(click.selectedID == nil && click.annotations.last?.rect ==
                     CGRect(x: 60, y: 60, width: 35, height: 50)
                     && click.undoStack.count == 1 && click.redoStack.count == 1,
                     "the shape takes its dragged bounds before selection or history changes")
        click.endDrag(at: end, isTap: false)
        suite.expect(click.selectedID == drawing && click.draftID == nil && click.annotations.count == 2
                     && click.undoStack.last?.annotations.map(\.id) == [existing.id] && click.redoStack.isEmpty,
                     "releasing selects the new shape and records only the pre-drag annotations")
        let full = CGRect(origin: .zero, size: click.imageSize)
        let beforeCrop = click.undoStack.count
        for draft in [full, full.insetBy(dx: -4, dy: -3), full.insetBy(dx: 0.2, dy: 0.4)] {
            click.cropDraft = draft
            click.applyCrop()
            suite.expect(click.baseImage === frames[1] && click.undoStack.count == beforeCrop,
                         "a crop that clamps or rounds to the full canvas keeps its buffer and history")
        }
    }

    /// Exercises the full-size drawing contexts on demand. Each edit goes through
    /// the same expansion and history methods as the editor, using generated pixels.
    private static func largeCanvasHistory(_ suite: TestSuite) {
        let width = 5120, height = 2880
        let host = Host(image: frame(width: width, height: height))
        func footprint() -> UInt64? {
            var info = rusage_info_current()
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(getpid(), RUSAGE_INFO_CURRENT, $0)
                }
            }
            return status == 0 ? info.ri_phys_footprint : nil
        }
        var samples: [UInt64] = []
        for edit in 1...14 {
            let rect = CGRect(x: 0, y: 0, width: width + 4 * edit, height: height)
            let changed = autoreleasepool { host.commitCanvasExpansion(to: rect) }
            let retained = host.undoStack.reduce(0) { $0 + $1.image.bytesPerRow * $1.image.height }
            guard changed, retained <= Host.undoByteBudget else {
                suite.expect(false, "5K expansion must succeed and evict old buffers before the next edit")
                return
            }
            if [6, 10, 14].contains(edit) {
                guard let used = footprint() else {
                    suite.expect(false, "the test process exposes its physical footprint")
                    return
                }
                samples.append(used)
                print("5K edit \(edit): \(host.undoStack.count) undo states, " +
                      "\(retained >> 20) MiB history, \(used >> 20) MiB process footprint")
            }
        }
        let bytesPerFrame = UInt64(host.baseImage.bytesPerRow * host.baseImage.height)
        suite.expect(samples.max()! - samples.min()! <= 2 * bytesPerFrame,
                     "5K edits reach a steady physical footprint within two frame buffers")
        let finalWidth = host.baseImage.width
        let available = host.undoStack.count
        suite.expect(available == 4, "four recent full 5K frames fit the history budget")
        for step in 1...4 {
            host.undo()
            suite.expect(host.baseImage.width == finalWidth - 4 * step,
                         "5K undo restores the recent canvas at step \(step)")
        }
        for step in 1...4 {
            host.redo()
            suite.expect(host.baseImage.width == finalWidth - 4 * (4 - step),
                         "5K redo restores the edited canvas at step \(step)")
        }
    }

    /// A crop owns its pixels instead of pointing into the frame it came from,
    /// with the same size, colour space and pixels.
    private static func cropOwnsItsPixels(_ suite: TestSuite) {
        let parent = ScreenshotImageLayerTests.solid(
            NSColor(deviceRed: 0.2, green: 0.5, blue: 0.8, alpha: 1), width: 1200, height: 800)
        let rect = CGRect(x: 100, y: 60, width: 800, height: 600)
        func buffer(_ image: CGImage) -> Int {
            (image.dataProvider?.data as Data?)?.count ?? 0
        }
        guard let window = parent.cropping(to: rect),
              let independent = ScreenshotSupport.independentImage(window)
        else {
            suite.expect(false, "a crop is copied into pixels of its own")
            return
        }
        suite.expect(independent.width == 800 && independent.height == 600,
                     "the copy keeps the crop's size")
        if let space = independent.colorSpace, let source = parent.colorSpace {
            suite.expect(CFEqual(space, source), "the copy keeps the crop's colour space")
        } else {
            suite.expect(false, "both the crop and its parent carry a colour space")
        }
        suite.expect(buffer(window) > buffer(independent) && buffer(independent) == 800 * 600 * 4,
                     "the crop holds its own buffer instead of the parent's: \(buffer(window)) then \(buffer(independent)) bytes")
        suite.expect(independent.bytesPerRow == 800 * 4,
                     "the copy stops reading rows of the parent")
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        suite.expect(ScreenshotImageLayerTests.bytes(independent, in: bounds)
                     == ScreenshotImageLayerTests.bytes(window, in: bounds),
                     "the copy keeps every pixel")
    }

    static func run(_ suite: TestSuite) {
        historyStopsByBytes(suite)
        closingWithInlineText(suite)
        if ProcessInfo.processInfo.environment["VORSSAINT_SCREENSHOT_MEMORY_SMOKE"] == "1" {
            largeCanvasHistory(suite)
        }
        cropOwnsItsPixels(suite)
        counterSizeAfterExpansion(suite)
        samplesAfterExpansion(suite)
        pasteFromClipboard(suite)
        pasteOnWholePixels(suite)
        spotlightAfterExpansion(suite)
        spotlightPastTheEdge(suite)
        leavingExpansion(suite)
        copyingMarks(suite)
        nudging(suite)
        constrainedDrags(suite)
        stayingInTheTool(suite)
        rememberingToolStyles(suite)
        undoingTheLook(suite)
        styledCaptions(suite)
        pickingSeveral(suite)
        pixelSelectionShapes(suite)
        selectingPixels(suite)
        editingSelectedPixels(suite)
        let base = ScreenshotCanvasSupportTests.image(width: 40, height: 40)
        let host = Host(image: base)
        let pasted = ScreenshotCanvasSupportTests.image(width: 20, height: 10)
        suite.expect(host.pasteImage(pasted), "valid paste succeeds")
        let id = host.selectedID
        let center = CGPoint(x: 20, y: 20)
        suite.expect(host.hitTest(center) == id, "image is selectable as a whole object")
        suite.expect(host.hitTest(center, includeShapeInteriors: false) == nil,
                     "image interiors remain available for new text and stickers")
        suite.expect(host.annotations.count == 1 && host.annotations[0].id == id,
                     "paste appends and selects a single object")
        suite.expect(host.commitCanvasExpansion(to: CGRect(x: -10, y: -20, width: 50, height: 60)),
                     "expansion commits")
        suite.expect(host.annotations[0].rect.origin == CGPoint(x: 20, y: 35),
                     "image shifts with the old content")
        suite.expect(host.undoStack.count == 2, "paste and expansion each produce one history entry")
        host.undo()
        suite.expect(host.baseImage === base && host.annotations[0].id == id, "undo expansion preserves paste")
        host.undo()
        suite.expect(host.annotations.isEmpty, "undo paste removes only the pasted object")
        host.redo()
        host.redo()
        suite.expect(host.baseImage.width == 50 && host.annotations[0].id == id, "redo restores both edits")
        let count = host.undoStack.count
        let current = host.baseImage
        suite.expect(!host.commitCanvasExpansion(to: CGRect(x: 0, y: 0, width: 1, height: 1)),
                     "an invalid expansion is rejected")
        suite.expect(host.baseImage === current && host.undoStack.count == count,
                     "failure leaves image and history unchanged")
    }

    /// Older blur areas keep their block size through a new canvas, and with
    /// it a sample of their own that must not change while the user draws.
    private static func samplesAfterExpansion(_ suite: TestSuite) {
        let base = ScreenshotImageLayerTests.solid(
            NSColor(deviceRed: 0.45, green: 0.5, blue: 0.55, alpha: 1), width: 40, height: 40)
        let host = Host(image: base)
        host.annotations = [ScreenshotSupport.Annotation(tool: .pixelate,
            rect: CGRect(x: 5, y: 5, width: 30, height: 30))]
        suite.expect(host.commitCanvasExpansion(to: CGRect(x: -20, y: -20, width: 80, height: 80)),
                     "a canvas with a blur area expands")
        suite.expect(host.annotations[0].renderReferenceSize == CGSize(width: 40, height: 40),
                     "a blur area keeps the size of the canvas it was drawn on")
        let area = host.annotations[0]
        let cache = ScreenshotRenderer.ImageLayerCache()
        let original = ScreenshotRenderer.BlurSources(image: host.baseImage, imageLayerCache: cache)
        func sample() -> CGImage? {
            cache.sources(for: area, images: [], original: original)?.mosaics[area.blurLevel]
        }
        guard let first = ScreenshotImageLayerTests.renderLayers(host.baseImage, host.annotations, cache: cache)
        else {
            suite.expect(false, "an expanded blur area renders")
            return
        }
        let firstSample = sample()
        host.annotations.append(ScreenshotSupport.Annotation(tool: .arrow,
            points: [CGPoint(x: 62, y: 66), CGPoint(x: 76, y: 74)]))
        guard let second = ScreenshotImageLayerTests.renderLayers(host.baseImage, host.annotations, cache: cache)
        else { return }
        suite.expect(firstSample != nil && sample() === firstSample
                     && ScreenshotImageLayerTests.bytes(first, in: area.rect)
                        == ScreenshotImageLayerTests.bytes(second, in: area.rect),
                     "after an expansion, a mark added elsewhere keeps an older blur area's sample and noise")
    }

    /// A spotlight moves with the content like any mark and dims the whole
    /// new canvas outside its regions, where transparent margins stay
    /// transparent. Pasted images below its topmost region dim, those above
    /// stay bright, and a blur area over an image keeps its sample however
    /// the regions change.
    private static func spotlightAfterExpansion(_ suite: TestSuite) {
        let base = ScreenshotImageLayerTests.solid(
            NSColor(deviceRed: 0.8, green: 0.8, blue: 0.8, alpha: 1), width: 40, height: 40)
        let below = ScreenshotImageLayerTests.layer(NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1),
                                                    CGRect(x: 25, y: 25, width: 10, height: 10))
        let spot = ScreenshotSupport.Annotation(tool: .spotlight, rect: CGRect(x: 5, y: 5, width: 10, height: 10))
        let above = ScreenshotImageLayerTests.layer(NSColor(deviceRed: 0, green: 1, blue: 0, alpha: 1),
                                                    CGRect(x: 25, y: 5, width: 10, height: 10))
        for fill in [ScreenshotCanvasSupport.Fill.transparent, .white] {
            let host = Host(image: base)
            host.expansionFill = fill
            host.annotations = [below, spot, above]
            guard host.commitCanvasExpansion(to: CGRect(x: -20, y: 0, width: 60, height: 40)),
                  let result = ScreenshotImageLayerTests.render(
                    host.baseImage, host.annotations,
                    sources: ScreenshotRenderer.BlurSources(image: host.baseImage))
            else {
                suite.expect(false, "\(fill): a canvas with a spotlight expands and exports")
                continue
            }
            func pixel(_ x: Int, _ y: Int) -> [UInt8] { ScreenshotCanvasSupportTests.pixel(result, x: x, y: y) }
            let margin = pixel(5, 20)
            suite.expect(host.annotations[1].rect == CGRect(x: 25, y: 5, width: 10, height: 10)
                         && host.annotations[1].renderReferenceSize == nil,
                         "\(fill): a spotlight region moves with the content")
            suite.expect((200...208).contains(pixel(30, 10)[0])
                         && (95...110).contains(pixel(30, 30)[0])
                         && (fill == .transparent
                             ? margin[3] == 0
                             : margin[3] == 255 && (120...135).contains(margin[0])),
                         "\(fill): the dim covers the expanded canvas outside the region and keeps clear margins clear: \(margin)")
            suite.expect((120...135).contains(pixel(50, 30)[2]) && pixel(50, 10)[1] >= 250,
                         "\(fill): an image below the spotlight dims and one above stays bright")
        }
        let area = ScreenshotSupport.Annotation(tool: .pixelate, rect: CGRect(x: 22, y: 22, width: 16, height: 16))
        let cache = ScreenshotRenderer.ImageLayerCache()
        let sources = ScreenshotRenderer.BlurSources(image: base, imageLayerCache: cache)
        let images = ScreenshotRenderer.ImageLayerCache.images(
            below: area, among: [below], textRuns: nil, imageSize: CGSize(width: 40, height: 40))
        var marks = [below, area, spot]
        // The area lies outside every region in both renders, so it dims
        // alike, and only a rebuilt sample, with new noise, changes its pixels.
        let first = ScreenshotImageLayerTests.render(base, marks, sources: sources)
        let rebuilt = ScreenshotImageLayerTests.render(
            base, marks, sources: ScreenshotRenderer.BlurSources(
                image: base, imageLayerCache: ScreenshotRenderer.ImageLayerCache()))
        marks[2].rect = CGRect(x: 2, y: 2, width: 6, height: 6)
        marks.append(ScreenshotSupport.Annotation(tool: .spotlight, rect: CGRect(x: 20, y: 0, width: 8, height: 8)))
        let second = ScreenshotImageLayerTests.render(base, marks, sources: sources)
        guard let first, let rebuilt, let second else {
            suite.expect(false, "a blur area over an image renders beside spotlight regions")
            return
        }
        let firstBytes = ScreenshotImageLayerTests.bytes(first, in: area.rect)
        suite.expect(!images.isEmpty && firstBytes != ScreenshotImageLayerTests.bytes(rebuilt, in: area.rect),
                     "a blur area over an image gets new noise with a new sample")
        suite.expect(firstBytes == ScreenshotImageLayerTests.bytes(second, in: area.rect),
                     "drawing or moving spotlight regions keeps the sample of a blur area over an image")
    }

    /// Only the part of a spotlight region on the image lights anything, so
    /// an expansion keeps just that part: what lay past the old edge must
    /// not light the new margin, and a region that lit nothing must not
    /// start dimming the canvas.
    private static func spotlightPastTheEdge(_ suite: TestSuite) {
        let base = ScreenshotImageLayerTests.solid(
            NSColor(deviceRed: 0.8, green: 0.8, blue: 0.8, alpha: 1), width: 40, height: 40)
        let grow = CGRect(x: 0, y: 0, width: 60, height: 40)
        let overshooting = Host(image: base)
        overshooting.annotations = [ScreenshotSupport.Annotation(
            tool: .spotlight, rect: CGRect(x: 30, y: 5, width: 16, height: 10))]
        if overshooting.commitCanvasExpansion(to: grow),
           let result = ScreenshotImageLayerTests.render(
            overshooting.baseImage, overshooting.annotations,
            sources: ScreenshotRenderer.BlurSources(image: overshooting.baseImage)) {
            let beside = ScreenshotCanvasSupportTests.pixel(result, x: 43, y: 10)
            let margin = ScreenshotCanvasSupportTests.pixel(result, x: 50, y: 30)
            suite.expect(overshooting.annotations.map(\.rect) == [CGRect(x: 30, y: 5, width: 10, height: 10)]
                         && (200...208).contains(ScreenshotCanvasSupportTests.pixel(result, x: 35, y: 10)[0])
                         && (120...135).contains(beside[0]) && (120...135).contains(margin[0]),
                         "a spotlight region past the old edge lights only the content it covered: \(beside) \(margin)")
        } else {
            suite.expect(false, "a canvas with a region past its edge expands and exports")
        }
        let outside = Host(image: base)
        outside.annotations = [ScreenshotSupport.Annotation(
            tool: .spotlight, rect: CGRect(x: 45, y: 5, width: 10, height: 10))]
        if outside.commitCanvasExpansion(to: grow),
           let result = ScreenshotImageLayerTests.render(
            outside.baseImage, outside.annotations,
            sources: ScreenshotRenderer.BlurSources(image: outside.baseImage)) {
            let content = ScreenshotCanvasSupportTests.pixel(result, x: 20, y: 20)
            let margin = ScreenshotCanvasSupportTests.pixel(result, x: 50, y: 30)
            suite.expect(outside.annotations.isEmpty && (200...208).contains(content[0]) && margin[0] >= 250,
                         "a spotlight region off the image still dims nothing after an expansion toward it: \(content) \(margin)")
        } else {
            suite.expect(false, "a canvas with a region off its image expands and exports")
        }
    }

    /// A layer off the pixel grid is resampled with every export, so an odd
    /// size difference or a fractional drag would blur a pasted screenshot.
    private static func pasteOnWholePixels(_ suite: TestSuite) {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 31, pixelsHigh: 20,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        for y in 0..<20 {
            for x in 0..<31 {
                let level: CGFloat = x % 2 == 0 ? 0 : 1
                bitmap.setColor(NSColor(deviceRed: level, green: level, blue: level, alpha: 1), atX: x, y: y)
            }
        }
        let stripes = bitmap.cgImage!
        let source = ScreenshotImageLayerTests.bytes(stripes, in: CGRect(x: 0, y: 0, width: 31, height: 20))
        let host = Host(image: ScreenshotImageLayerTests.solid(
            NSColor(deviceRed: 0.45, green: 0.5, blue: 0.55, alpha: 1), width: 40, height: 40))
        func exported() -> [UInt8] {
            guard let rect = host.annotations.first?.rect,
                  let image = ScreenshotImageLayerTests.render(host.baseImage, host.annotations, sources: .none)
            else { return [] }
            return ScreenshotImageLayerTests.bytes(image, in: rect)
        }
        suite.expect(host.pasteImage(stripes), "a paste narrower than the canvas by an odd width succeeds")
        let pasted = host.annotations.first?.rect ?? .zero
        suite.expect(pasted == CGRect(x: 4, y: 10, width: 31, height: 20) && exported() == source,
                     "a paste centered on an odd size difference sits on whole pixels and exports pixel for pixel: \(pasted)")
        host.pressedID = host.selectedID
        host.dragStart = CGPoint(x: 10, y: 10)
        host.continueSelectDrag(to: CGPoint(x: 12.3, y: 13.7))
        let moved = host.annotations.first?.rect ?? .zero
        suite.expect(moved == CGRect(x: pasted.minX + 2, y: pasted.minY + 4, width: 31, height: 20)
                     && exported() == source,
                     "a pasted image dragged by a fractional distance stays on whole pixels: \(moved)")
    }

    private static func pasteFromClipboard(_ suite: TestSuite) {
        let lane = Paste.GeneralPasteboardAccess.shared
        let service = Paste.ScreenshotService.self
        service.reads = 0
        service.decodes = 0
        service.offLane = false
        Paste.NSSound.beeps = 0
        service.image = NSImage(cgImage: ScreenshotCanvasSupportTests.image(width: 30, height: 20),
                                size: NSSize(width: 30, height: 20))
        let host = Paste.Host(model: Host(image: ScreenshotCanvasSupportTests.image(width: 40, height: 40)))
        host.pasteImageFromClipboard()
        suite.expect(service.reads == 0 && lane.queued == 1,
                     "Command-V leaves the clipboard read to the pasteboard lane")
        lane.run()
        suite.expect(service.reads == 1 && service.decodes == 1 && !service.offLane,
                     "the clipboard image is read and decoded on the pasteboard lane")
        let pasted = host.model.annotations.first
        suite.expect(host.model.annotations.count == 1 && pasted?.imageAsset?.image.width == 30
                     && pasted?.rect.size == CGSize(width: 30, height: 20) && Paste.NSSound.beeps == 0,
                     "the clipboard image lands as a layer, pixel for pixel")
        host.pasteImageFromClipboard()
        host.window = nil
        lane.run()
        suite.expect(host.model.annotations.count == 1 && Paste.NSSound.beeps == 0,
                     "a clipboard read that finishes after the editor closed pastes nothing")
        host.window = NSObject()
        service.image = nil
        host.pasteImageFromClipboard()
        lane.run()
        suite.expect(host.model.annotations.count == 1 && Paste.NSSound.beeps == 1,
                     "a clipboard without an image beeps")
    }

    private static func counterSizeAfterExpansion(_ suite: TestSuite) {
        let context = CGContext(data: nil, width: 800, height: 800,
                                bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 800, height: 800))
        let host = Host(image: context.makeImage()!)
        host.annotations = [ScreenshotSupport.Annotation(tool: .counter,
            rect: CGRect(x: 100, y: 100, width: 0, height: 0), number: 1)]
        suite.expect(host.commitCanvasExpansion(to: CGRect(x: 0, y: 0, width: 1600, height: 1600)),
                     "large canvas expansion commits without resizing existing counters")
        guard let image = ScreenshotImageLayerTests.renderLayers(host.baseImage, host.annotations,
            cache: ScreenshotRenderer.ImageLayerCache()) else {
            suite.expect(false, "expanded counter exports")
            return
        }
        let inside = ScreenshotCanvasSupportTests.pixel(image, x: 112, y: 100)
        let outside = ScreenshotCanvasSupportTests.pixel(image, x: 125, y: 100)
        suite.expect(inside[0] > inside[1] && outside == [255, 255, 255, 255],
                     "rendered counter keeps its original diameter after expansion")
        host.undo()
        suite.expect(host.annotations[0].renderReferenceSize == nil,
                     "undo restores the counter's original rendering state")
    }
}
