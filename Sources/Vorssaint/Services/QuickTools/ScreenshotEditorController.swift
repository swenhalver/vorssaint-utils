// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import Carbon.HIToolbox
import SwiftUI
import Vision

/// Everything the annotation editor can do to one capture: the mutable
/// document (image, annotations, undo history) and the export paths. The
/// SwiftUI editor view observes this model; geometry is in image pixels.
final class ScreenshotEditorModel: ObservableObject, BackdropEditing {
    @Published private(set) var baseImage: CGImage
    @Published var annotations: [ScreenshotSupport.Annotation] = []
    /// How dark a spotlight turns everything outside its regions,
    /// remembered between captures like the blur strength.
    @Published var spotlightDimStrength: CGFloat {
        didSet {
            UserDefaults.standard.set(Double(spotlightDimStrength),
                                      forKey: DefaultsKey.screenshotSpotlightDim)
            lookDidChange { $0.spotlightDim = oldValue }
            refreshDirtyState()
        }
    }
    @Published var expansionFill = ScreenshotCanvasSupport.Fill.white
    @Published private(set) var expansionDraft: CGRect?
    @Published private(set) var expansionRejected = false
    private var expansionHandle: ScreenshotSupport.Handle?
    private var expansionStartPoint: CGPoint?

    /// The picked mark whose style the bar shows and whose grips appear.
    /// Setting it picks that mark alone; `selectGroup` picks several.
    @Published var selectedID: UUID? {
        didSet {
            selectedIDs = selectedID.map { [$0] } ?? []
            // With nothing picked, the bar shows what the active tool draws.
            if selectedID == nil, oldValue != nil { showToolStyle() }
        }
    }
    /// Every picked mark, the primary `selectedID` among them. Moving,
    /// nudging, styling, copying and deleting act on all of them.
    @Published private(set) var selectedIDs: Set<UUID> = []
    /// The box a drag on empty canvas draws with Select; every mark it
    /// touches is picked.
    @Published private(set) var marqueeRect: CGRect?
    /// The pixels the rectangular selection tool holds, shown with marching
    /// ants. Copy, cut, delete, crop and duplicate act on them.
    @Published private(set) var pixelSelection: ScreenshotPixelSelection?
    @Published var editingTextID: UUID? {
        didSet {
            guard editingTextID != oldValue else { return }
            editingText = editingTextID.flatMap { id in
                annotations.first { $0.id == id }?.text
            } ?? ""
        }
    }
    @Published var editingText = ""
    @Published var tool: ScreenshotSupport.Tool {
        didSet {
            UserDefaults.standard.set(tool.rawValue, forKey: DefaultsKey.screenshotLastTool)
            if oldValue == .expandCanvas, tool != .expandCanvas { cancelCanvasExpansion() }
            if tool != .marquee { pixelSelection = nil }
            if tool != .select { clearTextSelection() }
            if tool != oldValue, tool != .select {
                selectedID = nil
                editingTextID = nil
            }
            if tool == .crop, oldValue != .crop {
                selectedID = nil
                cropDraft = CGRect(origin: .zero, size: imageSize)
            } else if oldValue == .crop {
                cropDraft = nil
                cropLoupePoint = nil
            }
            if tool != oldValue, selectedID == nil { showToolStyle() }
        }
    }
    /// True while Command is held over the editor, which turns any drawing
    /// tool into Select until it is let go.
    @Published private(set) var commandHeld = false
    /// The tool a press would use now: Select while Command is held, unless
    /// the active tool works on the whole capture.
    var pointerTool: ScreenshotSupport.Tool {
        commandHeld && ![.crop, .expandCanvas].contains(tool) ? .select : tool
    }

    func commandKeyChanged(_ down: Bool) {
        if commandHeld != down { commandHeld = down }
    }

    /// Words recognized in the capture and selectable with the select tool.
    @Published private(set) var textWords: [ScreenshotSupport.RecognizedWord] = []
    /// The recognized words joined into the runs text only blur areas cover,
    /// or nil until recognition has read all of the current capture.
    @Published private(set) var textRuns: [CGRect]?
    /// Runs a crop carried over to the capture it made. Recognition misses a
    /// line the crop cut through, so the cropped capture's runs keep these
    /// once it is read, and after an undo or redo back to it.
    private var carriedRuns: [ObjectIdentifier: [CGRect]] = [:]
    @Published private(set) var selectedWordIndexes: [Int] = []
    private var textSelectionAnchor: CGPoint?
    /// A QR code found in the capture, offered as a copy or open action.
    @Published private(set) var qrReading: BarcodeDetector.Reading?
    // The style bar's values: what the active tool draws next, or a picked
    // mark's own style. Choosing one edits the picked mark and becomes the
    // default of that mark's tool, or of the active tool with nothing
    // picked. Showing one (`showStyle`) changes neither.
    @Published var color: ScreenshotSupport.ColorID {
        didSet {
            guard !showingStyle else { return }
            for target in styleTargets { toolStyles[target].color = color }
            applyStyleToSelection(.color)
        }
    }
    @Published var stroke: ScreenshotSupport.StrokeID {
        didSet {
            guard !showingStyle else { return }
            for target in styleTargets { toolStyles[target].stroke = stroke }
            applyStyleToSelection(.stroke)
        }
    }
    @Published var textSize: Int {
        didSet {
            guard !showingStyle else { return }
            toolStyles.textSize = textSize
            applyStyleToSelection(.textSize)
        }
    }
    @Published var textStyle: ScreenshotSupport.TextStyleID {
        didSet {
            guard !showingStyle else { return }
            toolStyles.textStyle = textStyle
            applyStyleToSelection(.textStyle)
        }
    }
    @Published var blurLevel: Int {
        didSet {
            guard !showingStyle else { return }
            toolStyles.blurLevel = blurLevel
            applyBlurToSelection(.blurLevel)
        }
    }
    @Published var blurStyle: ScreenshotSupport.BlurStyleID {
        didSet {
            guard !showingStyle else { return }
            toolStyles.blurStyle = blurStyle
            applyBlurToSelection(.blurStyle)
        }
    }
    @Published var blurTextOnly: Bool {
        didSet {
            guard !showingStyle else { return }
            toolStyles.blurTextOnly = blurTextOnly
            applyBlurToSelection(.blurTextOnly)
        }
    }
    @Published var arrowStyle: ScreenshotSupport.ArrowStyleID {
        didSet {
            guard !showingStyle else { return }
            toolStyles.arrowStyle = arrowStyle
            applyStyleToSelection(.arrowStyle)
        }
    }
    @Published var sticker: ScreenshotSupport.StickerID {
        didSet {
            guard !showingStyle else { return }
            toolStyles.sticker = sticker
            applyStickerToSelection()
        }
    }
    /// What each tool draws next, remembered between captures.
    private var toolStyles: ScreenshotSupport.ToolStyles {
        didSet {
            guard toolStyles != oldValue else { return }
            let defaults = UserDefaults.standard
            defaults.set(toolStyles.encodedLooks(), forKey: DefaultsKey.screenshotToolStyles)
            defaults.set(toolStyles.textSize, forKey: DefaultsKey.screenshotLastTextSize)
            defaults.set(toolStyles.textStyle.rawValue, forKey: DefaultsKey.screenshotLastTextStyle)
            defaults.set(toolStyles.blurLevel, forKey: DefaultsKey.screenshotLastBlurLevel)
            defaults.set(toolStyles.blurStyle.rawValue, forKey: DefaultsKey.screenshotLastBlurStyle)
            defaults.set(toolStyles.blurTextOnly, forKey: DefaultsKey.screenshotLastBlurTextOnly)
            defaults.set(toolStyles.arrowStyle.rawValue, forKey: DefaultsKey.screenshotLastArrowStyle)
            defaults.set(toolStyles.sticker.rawValue, forKey: DefaultsKey.screenshotLastSticker)
        }
    }
    /// True while the bar shows a style without anyone choosing it.
    private var showingStyle = false
    @Published var annotationShadowsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(annotationShadowsEnabled,
                                      forKey: DefaultsKey.screenshotAnnotationShadows)
            lookDidChange { $0.shadows = oldValue }
            refreshDirtyState()
        }
    }
    /// The full backdrop configuration (kind, colors or image, margin and
    /// corner sliders), persisted as JSON and applied live on the canvas.
    @Published var backdropStyle: ScreenshotSupport.BackdropStyle {
        didSet {
            UserDefaults.standard.set(backdropStyle.encoded(),
                                      forKey: DefaultsKey.screenshotBackdropStyle)
            reloadBackdropImageIfNeeded()
            lookDidChange { $0.backdrop = oldValue }
            refreshDirtyState()
        }
    }
    /// Custom backdrops the user chose to keep.
    @Published private(set) var backdropPresets: [ScreenshotSupport.BackdropStyle] {
        didSet {
            UserDefaults.standard.set(
                ScreenshotSupport.encodedBackdropPresets(backdropPresets),
                forKey: DefaultsKey.screenshotBackdropPresets)
        }
    }
    /// Loaded image for an image-kind backdrop; nil when missing on disk,
    /// which quietly renders as no backdrop.
    @Published private(set) var backdropImage: CGImage?
    /// A mark of your own over the capture, persisted as JSON like the
    /// backdrop and applied live on the canvas.
    @Published var watermarkStyle: ScreenshotSupport.WatermarkStyle {
        didSet {
            UserDefaults.standard.set(watermarkStyle.encoded(),
                                      forKey: DefaultsKey.screenshotWatermarkStyle)
            reloadWatermarkImageIfNeeded()
            lookDidChange { $0.watermark = oldValue }
            refreshDirtyState()
        }
    }
    /// Loaded picture for an image-kind watermark; nil when missing on disk,
    /// which quietly draws nothing.
    @Published private(set) var watermarkImage: CGImage?
    /// Watermarks the user chose to keep.
    @Published private(set) var watermarkPresets: [ScreenshotSupport.WatermarkStyle] {
        didSet {
            UserDefaults.standard.set(
                ScreenshotSupport.encodedWatermarkPresets(watermarkPresets),
                forKey: DefaultsKey.screenshotWatermarkPresets)
        }
    }
    @Published var cropDraft: CGRect?
    /// Exact image pixel under a crop resize grip. Nil while moving the
    /// whole crop so the loupe appears only when it adds precision.
    @Published private(set) var cropLoupePoint: CGPoint?
    /// Continuous zoom (view points per image pixel); nil fits the window.
    @Published var zoomOverride: CGFloat?
    /// What the view actually laid out last, so pinch and scroll zoom start
    /// from the visible scale even in fit mode. Plain var on purpose: the
    /// view writes it during layout.
    var currentDisplayZoom: CGFloat = 0.5
    // The toolbar commits the active caption before stepping through history.
    var canUndo: Bool {
        !undoStack.isEmpty || hasPendingTextChanges
    }

    var canRedo: Bool {
        !redoStack.isEmpty && !hasPendingTextChanges
    }
    /// True while there is work that never left the app: closing then asks.
    @Published private(set) var isDirty = false

    let scale: CGFloat
    /// Sampled mosaics of the base image, one per blur level in use.
    private(set) var pixelated: [Int: CGImage] = [:]
    /// Small soft blurs of the base image, one per blur level in use.
    private(set) var softBlurred: [Int: CGImage] = [:]
    private let eraseCache = ScreenshotRenderer.EraseCache()
    private let imageLayerCache = ScreenshotRenderer.ImageLayerCache()

    /// What blur areas paint from, shared by the canvas and the exporter.
    var blurSources: ScreenshotRenderer.BlurSources {
        ScreenshotRenderer.BlurSources(mosaics: pixelated,
                                       softBlurs: softBlurred,
                                       image: baseImage,
                                       eraseCache: eraseCache,
                                       textRuns: textRuns,
                                       imageLayerCache: imageLayerCache)
    }

    /// One step of history: the capture, its marks and its look.
    typealias HistoryState = (image: CGImage, annotations: [ScreenshotSupport.Annotation],
                              look: ScreenshotSupport.CanvasLook)
    private var undoStack: [HistoryState] = []
    private var redoStack: [HistoryState] = []
    /// True while undo or redo puts a look back, which is no new step.
    private var restoringHistory = false
    /// True while a slider is held: its changes join one undo step, however
    /// long the drag pauses.
    private var holdingSlider = false
    private static let undoLimit = 60
    /// Undo also stops by memory, so a few full captures on a 5K or 6K
    /// display cannot pile up into gigabytes of history.
    private static let undoByteBudget = 256 << 20
    /// A mark costs far less than a frame, but a long session adds up and
    /// should not be free. An estimate, not a measurement.
    private static let undoAnnotationBytes = 512
    private weak var cleanImage: CGImage?
    private var cleanAnnotations: [ScreenshotSupport.SavedAnnotation] = []
    private var cleanBackdropStyle = ScreenshotSupport.BackdropStyle()
    private var cleanWatermarkStyle = ScreenshotSupport.WatermarkStyle()
    private var cleanAnnotationShadowsEnabled = false
    private var cleanSpotlightDimStrength: CGFloat = 0.5

    // Gesture state, in image pixels.
    private var dragStart: CGPoint = .zero
    /// The shape a drag is drawing, until it lands.
    @Published private(set) var draftID: UUID?
    private var moveOrigin: CGRect = .zero
    private var movePoints: [CGPoint] = []
    private var activeHandle: ScreenshotSupport.Handle?
    private var cropResizeOrigin: CGRect?
    private var cropMoveOrigin: CGRect?
    private var cropSelectionOrigin: CGRect?
    private var dragRegistered = false
    /// Shift at the press: moving a mark drags a copy and leaves the
    /// original, and a click without moving adds or drops the mark.
    private var copiesOnMove = false
    /// The mark a Select press landed on. What it moves is decided once
    /// the pointer moves: the whole group when it is in it, else just it.
    private var pressedID: UUID?
    /// Each moving mark as it was when the move began.
    private var moveOrigins: [ScreenshotSupport.Annotation] = []
    /// What was picked when a marquee began; Shift adds the marquee to it.
    private var marqueeBase: Set<UUID>?
    /// What a press with the selection tool does as it drags.
    private enum PixelDraw { case replace, add, subtract, move }
    private var pixelDraw: PixelDraw?
    /// The pixel selection as it was at a Shift or Option press, which the
    /// rectangle being drawn adds to or takes from.
    private var pixelSelectionBase: ScreenshotPixelSelection?
    /// The tool a press began with; it stays for that whole drag even if
    /// Command goes up or down before the release.
    private(set) var gestureTool: ScreenshotSupport.Tool = .select
    /// The press ended a text edit. Clicking off text only commits it, so
    /// that click places no new text, sticker or counter.
    private var pressCommittedText = false
    /// The pointer's last place in a drag that has moved, and Shift and
    /// Option as they were then. Both are read live: holding or letting go
    /// of a key mid-drag reshapes what is being drawn or resized.
    private var lastDragPoint: CGPoint?
    private var dragModifiers = ScreenshotSupport.DragModifiers()
    private var editingSelectedAnnotation = false
    private var newTextID: UUID?
    /// True briefly while arrow keys move the selection, so the canvas shows
    /// where it now sits.
    @Published private(set) var showsPositionReadout = false
    private var positionReadoutHide: DispatchWorkItem?
    /// The last change that may take the next change of the same kind into
    /// its undo step, such as a held arrow key. Any other undo step ends it.
    private var undoCoalescing: (key: String, time: TimeInterval)?
    private static let undoCoalescingInterval: TimeInterval = 1
    /// System uptime of the last press, drag or release in the editor window.
    /// Nothing on screen reads it, so it is not published.
    private(set) var lastPointerActivityUptime: TimeInterval = -.infinity

    /// Where the pointer is over the canvas, in image pixels; nil off it.
    /// It places the right-click menu's actions, so it is not published.
    var hoverImagePoint: CGPoint?

    func notePointerActivity() {
        lastPointerActivityUptime = ProcessInfo.processInfo.systemUptime
    }

    var imageSize: CGSize {
        CGSize(width: baseImage.width, height: baseImage.height)
    }

    /// Natural on-screen size in points (pixels over capture scale).
    var pointSize: CGSize {
        CGSize(width: CGFloat(baseImage.width) / scale, height: CGFloat(baseImage.height) / scale)
    }

    init(image: CGImage, scale: CGFloat) {
        baseImage = image
        self.scale = scale
        let defaults = UserDefaults.standard
        let startingTool = ScreenshotSupport.Tool.startingTool(
            remembered: defaults.string(forKey: DefaultsKey.screenshotLastTool),
            hiddenRaw: defaults.string(forKey: DefaultsKey.screenshotHiddenTools))
        tool = startingTool
        // The colour and thickness last used by any tool, before each tool
        // kept its own, start every tool nothing was chosen for yet.
        var styles = ScreenshotSupport.ToolStyles(
            fallback: .init(color: ScreenshotSupport.ColorID.sanitized(
                                defaults.string(forKey: DefaultsKey.screenshotLastColor)),
                            stroke: ScreenshotSupport.StrokeID.sanitized(
                                defaults.string(forKey: DefaultsKey.screenshotLastStroke))),
            textSize: ScreenshotSupport.sanitizedTextSize(
                defaults.integer(forKey: DefaultsKey.screenshotLastTextSize)),
            textStyle: ScreenshotSupport.TextStyleID.sanitized(
                defaults.string(forKey: DefaultsKey.screenshotLastTextStyle)),
            arrowStyle: ScreenshotSupport.ArrowStyleID.sanitized(
                defaults.string(forKey: DefaultsKey.screenshotLastArrowStyle)),
            blurLevel: ScreenshotSupport.BlurStrength.startingLevel(
                remembered: defaults.integer(forKey: DefaultsKey.screenshotLastBlurLevel)),
            blurStyle: ScreenshotSupport.BlurStyleID.sanitized(
                defaults.string(forKey: DefaultsKey.screenshotLastBlurStyle)),
            blurTextOnly: defaults.bool(forKey: DefaultsKey.screenshotLastBlurTextOnly),
            sticker: ScreenshotSupport.StickerID.sanitized(
                defaults.string(forKey: DefaultsKey.screenshotLastSticker)))
        styles.decodeLooks(defaults.string(forKey: DefaultsKey.screenshotToolStyles))
        toolStyles = styles
        let barStyle = styles.barStyle(for: startingTool)
        color = barStyle.color ?? styles.fallback.color
        stroke = barStyle.stroke ?? styles.fallback.stroke
        textSize = styles.textSize
        textStyle = styles.textStyle
        blurLevel = styles.blurLevel
        blurStyle = styles.blurStyle
        blurTextOnly = styles.blurTextOnly
        arrowStyle = styles.arrowStyle
        sticker = styles.sticker
        spotlightDimStrength = ScreenshotSupport.sanitizedSpotlightDim(
            CGFloat(defaults.double(forKey: DefaultsKey.screenshotSpotlightDim)))
        annotationShadowsEnabled = defaults.bool(
            forKey: DefaultsKey.screenshotAnnotationShadows)
        let rawStyle = defaults.string(forKey: DefaultsKey.screenshotBackdropStyle) ?? ""
        backdropStyle = ScreenshotSupport.BackdropStyle.decoded(rawStyle)
        backdropPresets = ScreenshotSupport.decodedBackdropPresets(
            defaults.string(forKey: DefaultsKey.screenshotBackdropPresets))
        watermarkStyle = ScreenshotSupport.WatermarkStyle.decoded(
            defaults.string(forKey: DefaultsKey.screenshotWatermarkStyle))
        watermarkPresets = ScreenshotSupport.decodedWatermarkPresets(
            defaults.string(forKey: DefaultsKey.screenshotWatermarkPresets))
        pixelated = [:]
        reloadBackdropImageIfNeeded()
        reloadWatermarkImageIfNeeded()
        recordCleanState()
    }

    /// Backdrop margin in image pixels for the current settings; zero while
    /// the backdrop is off. The live canvas and the exporter share this.
    var backdropPaddingPixels: CGFloat {
        showsBackdrop
            ? ScreenshotSupport.backdropPadding(for: imageSize,
                                                factor: CGFloat(backdropStyle.padding))
            : 0
    }

    /// Corner rounding of the capture card in image pixels.
    var cardCornerPixels: CGFloat {
        ScreenshotSupport.cardCornerRadius(for: imageSize,
                                           factor: CGFloat(backdropStyle.cornerRadius))
    }

    /// The card's outline, which its shadow follows: a window's own rounded
    /// corners when they are rounder than the user's, as the exporter draws.
    var cardOutlineCornerPixels: CGFloat {
        max(cardCornerPixels, baseImageCornerPixels)
    }

    /// Read once per picture: a crop or a canvas change makes a new one.
    private var measuredBaseImageCorner: (image: CGImage, radius: CGFloat)?

    private var baseImageCornerPixels: CGFloat {
        if let measured = measuredBaseImageCorner, measured.image === baseImage { return measured.radius }
        let radius = ScreenshotSupport.transparentCornerRadius(of: baseImage)
        measuredBaseImageCorner = (baseImage, radius)
        return radius
    }

    /// True when something actually paints behind the capture (an image
    /// backdrop whose file vanished counts as nothing).
    var showsBackdrop: Bool {
        if case .none = backdropFill { return false }
        return true
    }

    /// The style resolved into what the renderer paints, shared by the live
    /// canvas and the exporter.
    var backdropFill: ScreenshotRenderer.BackdropFill {
        let style = backdropStyle.sanitized()
        switch style.kind {
        case .none:
            return .none
        case .preset:
            guard let id = style.presetID,
                  let preset = ScreenshotSupport.BackdropID(rawValue: id)
            else { return .none }
            return .colors(preset.stops)
        case .solid, .gradient:
            let colors = (style.colors ?? []).map {
                (red: $0[0], green: $0[1], blue: $0[2])
            }
            return colors.isEmpty ? .none : .colors(colors)
        case .image:
            guard let backdropImage else { return .none }
            return .image(backdropImage)
        }
    }

    private func reloadBackdropImageIfNeeded() {
        guard backdropStyle.kind == .image, let path = backdropStyle.imagePath else {
            backdropImage = nil
            return
        }
        if backdropImage != nil, loadedBackdropPath == path { return }
        loadedBackdropPath = path
        backdropImage = Self.loadImageFile(path)
    }

    private var loadedBackdropPath: String?

    /// True when a mark actually draws: text with something typed, or a
    /// picture that loaded.
    var showsWatermark: Bool {
        switch watermarkStyle.sanitized().kind {
        case .none: return false
        case .text: return true
        case .image: return watermarkImage != nil
        }
    }

    private func reloadWatermarkImageIfNeeded() {
        guard watermarkStyle.kind == .image, let path = watermarkStyle.imagePath else {
            watermarkImage = nil
            return
        }
        if watermarkImage != nil, loadedWatermarkPath == path { return }
        loadedWatermarkPath = path
        watermarkImage = Self.loadImageFile(path)
    }

    private var loadedWatermarkPath: String?

    /// Loads and caps a backdrop or watermark picture; wallpapers can be 6K
    /// and neither needs more than the export canvas.
    private static func loadImageFile(_ path: String) -> CGImage? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - Backdrop presets

    /// Keeps the current custom backdrop (colors or image) in the presets
    /// row; duplicates are ignored.
    func saveCurrentBackdropAsPreset() {
        let style = backdropStyle.sanitized()
        guard style.kind != .none, style.kind != .preset else { return }
        var snapshot = style
        // A preset is the look, not this capture's sliders.
        snapshot.padding = 0.5
        snapshot.cornerRadius = 0.1
        snapshot.blur = 0
        guard !backdropPresets.contains(where: {
            var candidate = $0
            candidate.padding = 0.5
            candidate.cornerRadius = 0.1
            candidate.blur = 0
            return candidate == snapshot
        }) else { return }
        backdropPresets = Array((backdropPresets + [snapshot])
            .suffix(ScreenshotSupport.backdropPresetLimit))
    }

    func removeBackdropPreset(at index: Int) {
        guard backdropPresets.indices.contains(index) else { return }
        backdropPresets.remove(at: index)
    }

    // MARK: - Watermark presets

    /// Keeps the current mark, placement and all, in the presets row;
    /// duplicates are ignored.
    func saveCurrentWatermarkAsPreset() {
        let style = watermarkStyle.sanitized()
        guard style.kind != .none, !watermarkPresets.contains(style) else { return }
        watermarkPresets = Array((watermarkPresets + [style])
            .suffix(ScreenshotSupport.backdropPresetLimit))
    }

    func removeWatermarkPreset(at index: Int) {
        guard watermarkPresets.indices.contains(index) else { return }
        watermarkPresets.remove(at: index)
    }

    // MARK: - Selectable text on the canvas

    var selectedText: String {
        ScreenshotSupport.joinedWords(textWords, selected: selectedWordIndexes)
    }

    func clearTextSelection() {
        textSelectionAnchor = nil
        if !selectedWordIndexes.isEmpty { selectedWordIndexes = [] }
    }

    func wordIndex(at point: CGPoint) -> Int? {
        textWords.firstIndex { $0.rect.insetBy(dx: -2 * scale, dy: -2 * scale).contains(point) }
    }

    /// Word-level recognition of the base capture, off the main thread; the
    /// boxes land in image pixels with their line index.
    func recognizeText() {
        let image = baseImage
        let width = CGFloat(image.width)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let tiles = ScreenshotSupport.recognitionTiles(width: image.width, height: image.height)
            // One read per band, nil for a band recognition failed on. A band
            // left out or failed keeps text only areas covering all of
            // themselves, because its text is unknown.
            var reads: [[ScreenshotSupport.BandWord]?] = []
            var lineOffset = 0
            for band in tiles {
                guard let current = self, image === current.baseImage else { return }
                let tileY = band.rect.minY
                let currentHeight = band.rect.height
                guard let tile = image.cropping(to: band.rect) else { break }
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                request.automaticallyDetectsLanguage = true
                let handler = VNImageRequestHandler(cgImage: tile, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    reads.append(nil)
                    continue
                }
                func imageRect(_ box: CGRect) -> CGRect {
                    CGRect(x: box.minX * width,
                           y: tileY + (1 - box.maxY) * currentHeight,
                           width: box.width * width,
                           height: box.height * currentHeight)
                }
                let observations = request.results ?? []
                var read: [ScreenshotSupport.BandWord] = []
                for (line, observation) in observations.enumerated() {
                    let lineBox = imageRect(observation.boundingBox)
                    // A line read without any text is still text to cover.
                    guard let candidate = observation.topCandidates(1).first else {
                        read.append(ScreenshotSupport.BandWord(text: "", rect: nil, lineBox: lineBox,
                                                               line: lineOffset + line))
                        continue
                    }
                    let text = candidate.string
                    var searchStart = text.startIndex
                    for raw in text.split(separator: " ") {
                        let word = String(raw)
                        guard let range = text.range(of: word,
                                                   range: searchStart..<text.endIndex)
                        else { continue }
                        searchStart = range.upperBound
                        let box = try? candidate.boundingBox(for: range)?.boundingBox
                        read.append(ScreenshotSupport.BandWord(
                            text: word,
                            rect: box.map(imageRect),
                            lineBox: lineBox,
                            line: lineOffset + line))
                    }
                }
                reads.append(read)
                lineOffset += observations.count
            }
            let merged = ScreenshotSupport.mergedRecognition(reads, tiles: tiles)
            DispatchQueue.main.async { [weak self] in
                guard let self, image === self.baseImage else { return }
                self.textWords = merged.words
                self.textRuns = merged.runs.map { $0 + (self.carriedRuns[ObjectIdentifier(image)] ?? []) }
            }
        }
    }

    /// Scans the capture for a QR code off the main thread; the result drives
    /// the copy or open action in the toolbar. Re-run whenever the base image
    /// changes (crop, undo) so a cropped out code stops being offered.
    func recognizeQRCodes() {
        let image = baseImage
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let current = self, image === current.baseImage else { return }
            let reading = BarcodeDetector.read(image)
            DispatchQueue.main.async { [weak self] in
                guard let self, image === self.baseImage else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    self.qrReading = reading
                }
            }
        }
    }

    // MARK: - Zoom

    static let zoomRange: ClosedRange<CGFloat> = 0.05...3

    /// Multiplies the current zoom (pinch, ⌃ scroll, ⌘ plus and minus).
    func adjustZoom(by factor: CGFloat) {
        let current = zoomOverride ?? currentDisplayZoom
        zoomOverride = min(max(current * factor, Self.zoomRange.lowerBound),
                           Self.zoomRange.upperBound)
    }

    /// Absolute zoom for pinch gestures anchored at the gesture's start.
    func setZoom(_ zoom: CGFloat) {
        zoomOverride = min(max(zoom, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
    }

    func pasteImage(_ image: CGImage) -> Bool {
        guard ScreenshotCanvasSupport.validSize(CGSize(width: image.width, height: image.height))
        else { return false }
        let annotation = ScreenshotSupport.Annotation(
            tool: .image,
            rect: ScreenshotCanvasSupport.fittedImageRect(image, canvas: imageSize),
            imageAsset: ScreenshotSupport.ImageAsset(image: image))
        registerUndo()
        clearTextSelection()
        tool = .select
        annotations.append(annotation)
        selectedID = annotation.id
        return true
    }

    func commitCanvasExpansion(to rect: CGRect) -> Bool {
        let oldSize = CGSize(width: baseImage.width, height: baseImage.height)
        guard rect != CGRect(origin: .zero, size: oldSize),
              let expanded = ScreenshotCanvasSupport.expandedImage(baseImage, to: rect, fill: expansionFill)
        else { return false }
        registerUndo()
        let oldBounds = CGRect(origin: .zero, size: oldSize)
        annotations = annotations.compactMap { annotation in
            var moved = annotation
            // A spotlight region lights only its part on the image. Past the
            // old edge it would land in the new margin and light it, or start
            // dimming the canvas while lighting nothing of the content.
            if moved.tool == .spotlight {
                let lit = moved.rect.standardized.intersection(oldBounds)
                guard !lit.isEmpty else { return nil }
                moved.rect = lit
            }
            moved.rect = moved.rect.offsetBy(dx: -rect.minX, dy: -rect.minY)
            moved.points = moved.points.map { CGPoint(x: $0.x - rect.minX, y: $0.y - rect.minY) }
            if moved.tool == .counter || moved.tool == .pixelate {
                moved.renderReferenceSize = moved.renderReferenceSize ?? oldSize
            }
            return moved
        }
        let previousRuns = textRuns
        baseImage = expanded
        if let previousRuns {
            carriedRuns[ObjectIdentifier(expanded)] =
                previousRuns.map { $0.offsetBy(dx: -rect.minX, dy: -rect.minY) }
        }
        pixelated = [:]
        softBlurred = [:]
        textRuns = nil
        textWords = []
        clearTextSelection()
        selectedID = nil
        editingTextID = nil
        cropDraft = nil
        pixelSelection = nil
        pruneCarriedRuns()
        ensureBlurSamplesForAnnotations()
        recognizeText()
        recognizeQRCodes()
        return true
    }

    // MARK: - Undo

    /// `look` is the look before a change to it, which has already landed.
    private func registerUndo(excluding draftID: UUID? = nil, look: ScreenshotSupport.CanvasLook? = nil) {
        undoCoalescing = nil
        let previous = draftID.map { id in annotations.filter { $0.id != id } } ?? annotations
        undoStack.append((baseImage, previous, look ?? canvasLook))
        redoStack.removeAll()
        trimHistory(afterUndo: false)
        isDirty = true
    }

    /// One undo step for a run of the same change: a repeat within the
    /// coalescing interval of the last, or while a slider is held, joins its
    /// step instead of adding one.
    private func registerCoalescedUndo(_ key: String, now: TimeInterval,
                                       look: ScreenshotSupport.CanvasLook? = nil) {
        if let last = undoCoalescing, last.key == key,
           holdingSlider || now - last.time < Self.undoCoalescingInterval {
            undoCoalescing = (key, now)
            return
        }
        registerUndo(look: look)
        undoCoalescing = (key, now)
    }

    var canvasLook: ScreenshotSupport.CanvasLook {
        ScreenshotSupport.CanvasLook(backdrop: backdropStyle, watermark: watermarkStyle,
                                     shadows: annotationShadowsEnabled,
                                     spotlightDim: spotlightDimStrength)
    }

    /// Makes a change to the look an undo step. `revert` turns the look now
    /// back into the one before the change.
    private func lookDidChange(_ revert: (inout ScreenshotSupport.CanvasLook) -> Void) {
        guard !restoringHistory else { return }
        var previous = canvasLook
        revert(&previous)
        guard previous != canvasLook else { return }
        if let run = ScreenshotSupport.lookUndoRun(from: previous, to: canvasLook) {
            registerCoalescedUndo(run, now: ProcessInfo.processInfo.systemUptime, look: previous)
        } else {
            registerUndo(look: previous)
        }
    }

    /// A slider was pressed or let go. Letting go ends its undo step, so
    /// the next drag is a step of its own.
    func sliderEditingChanged(_ editing: Bool) {
        holdingSlider = editing
        if !editing { undoCoalescing = nil }
    }

    /// Both directions share one budget. Drop the most distant step first,
    /// preserving the immediate reverse operation even for an oversized image.
    private func trimHistory(afterUndo: Bool) {
        var references = [ObjectIdentifier: Int]()
        var bytes = 0
        func count(_ image: CGImage, by delta: Int) {
            let id = ObjectIdentifier(image)
            let previous = references[id, default: 0]
            let next = previous + delta
            references[id] = next
            if previous == 0 { bytes += image.bytesPerRow * image.height }
            if next == 0 { bytes -= image.bytesPerRow * image.height }
        }
        func count(_ state: HistoryState, by delta: Int) {
            count(state.image, by: delta)
            // A look is a few short values and is not charged.
            bytes += delta * state.annotations.count * Self.undoAnnotationBytes
            for annotation in state.annotations {
                if let image = annotation.imageAsset?.image { count(image, by: delta) }
            }
        }
        for state in undoStack { count(state, by: 1) }
        for state in redoStack { count(state, by: 1) }
        while undoStack.count + redoStack.count > 1,
              undoStack.count + redoStack.count > Self.undoLimit || bytes > Self.undoByteBudget {
            if undoStack.count > redoStack.count || (undoStack.count == redoStack.count && afterUndo) {
                count(undoStack.removeFirst(), by: -1)
            } else {
                count(redoStack.removeFirst(), by: -1)
            }
        }
    }

    func undo() {
        guard let last = undoStack.popLast() else { return }
        redoStack.append((baseImage, annotations, canvasLook))
        trimHistory(afterUndo: true)
        restore(last)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append((baseImage, annotations, canvasLook))
        trimHistory(afterUndo: false)
        restore(next)
    }

    /// Keeps carried runs only for captures the editor can still show.
    private func pruneCarriedRuns() {
        let live = Set([ObjectIdentifier(baseImage)] + (undoStack + redoStack).map { ObjectIdentifier($0.image) })
        carriedRuns = carriedRuns.filter { live.contains($0.key) }
    }

    private func restore(_ state: HistoryState) {
        let lead = selectedID
        cancelCanvasExpansion()
        undoCoalescing = nil
        restoringHistory = true
        if backdropStyle != state.look.backdrop { backdropStyle = state.look.backdrop }
        if watermarkStyle != state.look.watermark { watermarkStyle = state.look.watermark }
        if annotationShadowsEnabled != state.look.shadows { annotationShadowsEnabled = state.look.shadows }
        if spotlightDimStrength != state.look.spotlightDim { spotlightDimStrength = state.look.spotlightDim }
        restoringHistory = false
        if state.image !== baseImage {
            baseImage = state.image
            pixelated = [:]
            softBlurred = [:]
            // The runs belong to the other image. Text only areas cover all
            // of themselves until this one is read.
            textRuns = nil
            clearTextSelection()
            recognizeText()
            recognizeQRCodes()
        }
        annotations = state.annotations
        if pixelSelection?.bounds.size != imageSize { pixelSelection = nil }
        ensureBlurSamplesForAnnotations()
        // Picked marks that are still there stay picked, the bar showing
        // their style as the step left it.
        let surviving = selectedIDs
        selectedID = nil
        selectGroup(surviving, primary: lead)
        editingTextID = nil
        newTextID = nil
        cropDraft = nil
        refreshDirtyState()
    }

    func markExported() {
        recordCleanState()
    }

    private func recordCleanState() {
        cleanImage = baseImage
        cleanAnnotations = annotations.map(ScreenshotSupport.SavedAnnotation.init)
        cleanBackdropStyle = backdropStyle.sanitized()
        cleanWatermarkStyle = watermarkStyle.sanitized()
        cleanAnnotationShadowsEnabled = annotationShadowsEnabled
        cleanSpotlightDimStrength = spotlightDimStrength
        isDirty = false
    }

    private func refreshDirtyState() {
        isDirty = baseImage !== cleanImage
            || annotations.map(ScreenshotSupport.SavedAnnotation.init) != cleanAnnotations
            || backdropStyle.sanitized() != cleanBackdropStyle
            || watermarkStyle.sanitized() != cleanWatermarkStyle
            || annotationShadowsEnabled != cleanAnnotationShadowsEnabled
            // Without a region the dim changes nothing in the output.
            || (spotlightDimStrength != cleanSpotlightDimStrength
                && annotations.contains { $0.tool == .spotlight })
    }

    // MARK: - Selection styling

    /// The one style a bar control just changed.
    private enum StyleField {
        case color, stroke, textSize, textStyle, arrowStyle, blurLevel, blurStyle, blurTextOnly
    }

    /// Picked marks in drawing order.
    private var selectedIndexes: [Int] {
        annotations.indices.filter { selectedIDs.contains(annotations[$0].id) }
    }

    /// Applies a colour, thickness, text size or style, or arrow style just
    /// chosen to every picked mark it has meaning for, as one undo step.
    /// Only that one value changes, so picked marks of other kinds keep the
    /// rest of their own style.
    private func applyStyleToSelection(_ field: StyleField) {
        func changes(_ mark: ScreenshotSupport.Annotation) -> Bool {
            // Marks without a control for the value keep theirs, so picking
            // one never records an edit nobody made.
            let style = ScreenshotSupport.selectionStyle(for: mark)
            switch field {
            case .color: return style.color != nil && mark.color != color
            case .stroke: return style.stroke != nil && mark.stroke != stroke
            case .textSize: return mark.tool == .text && mark.textSize != textSize
            case .textStyle: return mark.tool == .text && mark.textStyle != textStyle
            case .arrowStyle: return mark.tool == .arrow && mark.arrowStyle != arrowStyle
            case .blurLevel, .blurStyle, .blurTextOnly: return false
            }
        }
        let changing = selectedIndexes.filter { annotations[$0].tool != .image && changes(annotations[$0]) }
        guard !changing.isEmpty else { return }
        // A caption still being typed for the first time has no step yet.
        if !(selectedIDs.count == 1 && selectedID == newTextID) { registerUndo() }
        for index in changing {
            switch field {
            case .color: annotations[index].color = color
            case .stroke: annotations[index].stroke = stroke
            case .arrowStyle:
                if arrowStyle == .scribbly {
                    annotations[index].scribbleSeed = ScreenshotSupport.randomScribbleSeed()
                }
                annotations[index].arrowStyle = arrowStyle
            case .textSize, .textStyle:
                if field == .textSize {
                    annotations[index].textSize = textSize
                } else {
                    annotations[index].textStyle = textStyle
                }
                annotations[index].rect = ScreenshotRenderer.textBounds(
                    annotations[index].text,
                    at: annotations[index].rect.origin,
                    textSize: annotations[index].textSize,
                    scale: scale,
                    style: annotations[index].textStyle)
            case .blurLevel, .blurStyle, .blurTextOnly:
                break
            }
        }
    }

    private func applyBlurToSelection(_ field: StyleField) {
        var changing: [(index: Int, style: ScreenshotSupport.BlurStyleID, level: Int)] = []
        for index in selectedIndexes where annotations[index].tool == .pixelate {
            let mark = annotations[index]
            let style = field == .blurStyle ? blurStyle : mark.blurStyle
            let level = field == .blurLevel ? blurLevel : mark.blurLevel
            let textOnly = field == .blurTextOnly ? blurTextOnly : mark.blurTextOnly
            guard style != mark.blurStyle || level != mark.blurLevel || textOnly != mark.blurTextOnly
            else { continue }
            changing.append((index, style, level))
        }
        guard !changing.isEmpty else { return }
        // The sample must exist before a mark points at it, or the redraw
        // would show the area uncovered. Without one the areas keep their look.
        guard changing.allSatisfy({ ensureBlurSample($0.style, level: $0.level) }) else {
            if let primary = selectedID.flatMap({ id in annotations.first { $0.id == id } }) {
                syncControls(to: primary)
            }
            return
        }
        registerUndo()
        for change in changing {
            annotations[change.index].blurLevel = change.level
            annotations[change.index].blurStyle = change.style
            if field == .blurTextOnly { annotations[change.index].blurTextOnly = blurTextOnly }
        }
        ensureBlurSamplesForAnnotations()
    }

    private func applyStickerToSelection() {
        let changing = selectedIndexes.filter {
            annotations[$0].tool == .sticker && annotations[$0].text != sticker.rawValue
        }
        guard !changing.isEmpty else { return }
        registerUndo()
        for index in changing { annotations[index].text = sticker.rawValue }
    }

    /// Shows the controls that have meaning for the picked annotation. It
    /// only shows them: what each tool draws next stays as it was.
    private func syncControls(to annotation: ScreenshotSupport.Annotation) {
        showStyle(ScreenshotSupport.selectionStyle(for: annotation),
                  sticker: annotation.tool == .sticker
                    ? ScreenshotSupport.StickerID.sanitized(annotation.text) : nil)
    }

    /// The bar shows what the active tool draws next.
    private func showToolStyle() {
        showStyle(toolStyles.barStyle(for: tool), sticker: toolStyles.sticker)
    }

    /// Puts values in the bar without choosing them, so no mark changes and
    /// no tool's default moves.
    private func showStyle(_ style: ScreenshotSupport.SelectionStyle,
                           sticker: ScreenshotSupport.StickerID?) {
        showingStyle = true
        defer { showingStyle = false }
        if let color = style.color { self.color = color }
        if let stroke = style.stroke { self.stroke = stroke }
        if let textSize = style.textSize { self.textSize = textSize }
        if let textStyle = style.textStyle { self.textStyle = textStyle }
        if let blurLevel = style.blurLevel { self.blurLevel = blurLevel }
        if let blurStyle = style.blurStyle { self.blurStyle = blurStyle }
        if let blurTextOnly = style.blurTextOnly { self.blurTextOnly = blurTextOnly }
        if let arrowStyle = style.arrowStyle { self.arrowStyle = arrowStyle }
        if let sticker { self.sticker = sticker }
    }

    /// Whose default a style choice becomes: the tools of the picked marks,
    /// or the active tool with nothing picked.
    private var styleTargets: Set<ScreenshotSupport.Tool> {
        let picked = Set(selectedIndexes.map { annotations[$0].tool })
        return picked.isEmpty ? [tool] : picked
    }

    // MARK: - Gestures (image-pixel coordinates)

    /// `copying` (Shift held at the press) makes moving a mark drag a copy
    /// of it, leaving the original in place. Resizing by a handle ignores it.
    /// With the selection tool Shift adds the new rectangle to the selection
    /// and `subtracting` (Option held at the press) takes it away.
    func beginDrag(at point: CGPoint, copying: Bool = false, subtracting: Bool = false,
                   afterCommittingText: Bool = false) {
        gestureTool = pointerTool
        let tool = gestureTool
        pressCommittedText = afterCommittingText
        dragStart = point
        dragRegistered = false
        copiesOnMove = copying
        editingSelectedAnnotation = false
        // A spotlight region claims only its handles and edge, so a drag
        // inside the one just drawn lights another region.
        if tool != .select, tool != .crop, tool != .expandCanvas,
           selectedAnnotationOwns(point, includingInterior: tool != .spotlight) {
            editingSelectedAnnotation = true
            beginSelectDrag(at: point)
            return
        }
        if tool != .select, tool != .crop, tool != .expandCanvas {
            selectedID = nil
        }
        switch tool {
        case .select:
            beginSelectDrag(at: point)
        case .crop:
            let bounds = CGRect(origin: .zero, size: imageSize)
            if let draft = cropDraft,
               let handle = ScreenshotSupport.handle(at: point, rect: draft,
                                                     tolerance: 14 * scale) {
                activeHandle = handle
                cropResizeOrigin = draft
                cropLoupePoint = handle.position(in: draft)
            } else if let draft = cropDraft,
                      ScreenshotSupport.startsNewCropSelection(
                        at: point, draft: draft, within: bounds) {
                cropSelectionOrigin = draft
            } else if let draft = cropDraft, draft.contains(point) {
                cropMoveOrigin = draft
            }
        case .arrow, .line:
            let annotation = ScreenshotSupport.Annotation(
                tool: tool, points: [point, point], color: toolStyles[tool].color,
                stroke: toolStyles[tool].stroke, arrowStyle: toolStyles.arrowStyle)
            annotations.append(annotation)
            draftID = annotation.id
        case .freehand:
            let annotation = ScreenshotSupport.Annotation(
                tool: tool, points: [point], color: toolStyles[tool].color,
                stroke: toolStyles[tool].stroke)
            annotations.append(annotation)
            draftID = annotation.id
        case .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight:
            if tool == .pixelate { ensureBlurSample(toolStyles.blurStyle, level: toolStyles.blurLevel) }
            let annotation = ScreenshotSupport.Annotation(
                tool: tool, rect: CGRect(origin: point, size: .zero),
                color: toolStyles[tool].color, stroke: toolStyles[tool].stroke,
                blurLevel: toolStyles.blurLevel, blurStyle: toolStyles.blurStyle,
                blurTextOnly: toolStyles.blurTextOnly)
            annotations.append(annotation)
            draftID = annotation.id
        case .expandCanvas:
            expansionRejected = false
            expansionDraft = CGRect(origin: .zero, size: imageSize)
            expansionHandle = ScreenshotCanvasSupport.expansionHandle(at: point,
                rect: CGRect(origin: .zero, size: imageSize),
                tolerance: ScreenshotCanvasSupport.expansionGripReach / max(currentDisplayZoom, 0.001))
            expansionStartPoint = expansionHandle == nil ? nil : point
        case .marquee:
            if let selection = pixelSelection, !copying, !subtracting, selection.contains(point) {
                pixelDraw = .move
            } else {
                pixelDraw = subtracting ? .subtract : copying ? .add : .replace
                pixelSelectionBase = copying || subtracting ? pixelSelection : nil
            }
        case .text, .sticker, .counter, .image:
            break
        }
    }

    private func beginSelectDrag(at point: CGPoint) {
        pressedID = nil
        marqueeBase = nil
        // Grips belong to a mark picked alone.
        if selectedIDs.count <= 1, let selectedID,
           let selected = annotations.first(where: { $0.id == selectedID }) {
            let tolerance = 12 * scale
            if selected.tool.resizesWithHandles,
               let handle = selected.tool == .image
                    ? ScreenshotCanvasSupport.imageHandle(at: point, rect: selected.rect, tolerance: tolerance)
                    : ScreenshotSupport.handle(at: point, rect: selected.rect, tolerance: tolerance) {
                activeHandle = handle
                moveOrigin = selected.rect
                return
            }
            if selected.points.count >= 2 {
                if hypot(point.x - selected.points[0].x, point.y - selected.points[0].y) < tolerance {
                    activeHandle = .topLeft
                    movePoints = selected.points
                    return
                }
                if hypot(point.x - selected.points[1].x, point.y - selected.points[1].y) < tolerance {
                    activeHandle = .bottomRight
                    movePoints = selected.points
                    return
                }
            }
        }
        if let hitID = hitTest(point), let hit = annotations.first(where: { $0.id == hitID }) {
            pressedID = hitID
            clearTextSelection()
            // A press on a picked mark keeps the group for the move, and a
            // Shift-press waits to see whether it copies or adds the mark.
            // Any other press picks the mark alone at once.
            if !selectedIDs.contains(hitID), !copiesOnMove {
                self.selectedID = nil
                syncControls(to: hit)
                self.selectedID = hitID
            }
        } else if let word = wordIndex(at: point) {
            // A drag over recognized text selects intersecting words.
            self.selectedID = nil
            textSelectionAnchor = point
            selectedWordIndexes = [word]
        } else {
            // Empty canvas: a drag draws a marquee. Shift keeps what is
            // picked and adds to it.
            marqueeBase = copiesOnMove ? selectedIDs : []
        }
    }

    /// Shift squares a box, keeps a corner's proportions and puts a line on
    /// 45° steps; Option grows a box from where the press began.
    func continueDrag(to point: CGPoint,
                      modifiers: ScreenshotSupport.DragModifiers = ScreenshotSupport.DragModifiers()) {
        lastDragPoint = point
        dragModifiers = modifiers
        if editingSelectedAnnotation {
            continueSelectDrag(to: point)
            return
        }
        switch gestureTool {
        case .select:
            continueSelectDrag(to: point)
        case .crop:
            let bounds = CGRect(origin: .zero, size: imageSize)
            if let handle = activeHandle, let origin = cropResizeOrigin {
                let rect = ScreenshotSupport.resizedRect(origin, dragging: handle, to: point)
                let snapped = ScreenshotSupport.pixelSnappedCropRect(rect, within: bounds)
                cropDraft = snapped
                cropLoupePoint = handle.position(in: snapped)
            } else if cropSelectionOrigin != nil {
                cropDraft = ScreenshotSupport.pixelSnappedCropRect(
                    ScreenshotSupport.selectionRect(from: dragStart, to: point),
                    within: bounds)
            } else if let origin = cropMoveOrigin {
                let delta = CGPoint(x: point.x - dragStart.x, y: point.y - dragStart.y)
                cropDraft = ScreenshotSupport.pixelSnappedCropRect(
                    ScreenshotSupport.movedRect(origin, by: delta, within: bounds),
                    within: bounds)
            }
        case .arrow, .line:
            let end = modifiers.shift ? ScreenshotSupport.angleSnappedPoint(point, from: dragStart) : point
            updateDraft { $0.points = [dragStart, end] }
        case .freehand:
            updateDraft { $0.points.append(point) }
        case .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight:
            updateDraft {
                $0.rect = ScreenshotSupport.selectionRect(from: dragStart, to: point,
                                                          square: modifiers.shift,
                                                          fromCenter: modifiers.option)
            }
        case .expandCanvas:
            if let handle = expansionHandle, let start = expansionStartPoint {
                let anchor = handle.position(in: CGRect(origin: .zero, size: imageSize))
                let target = CGPoint(x: anchor.x + point.x - start.x, y: anchor.y + point.y - start.y)
                expansionDraft = ScreenshotCanvasSupport.expandedRect(size: imageSize, handle: handle, point: target)
                expansionRejected = expansionDraft == nil
            }
        case .marquee:
            continuePixelSelectionDrag(to: point, modifiers: modifiers)
        case .text, .sticker, .counter, .image:
            break
        }
    }

    /// A drag inside the selection lifts its pixels into an image layer and
    /// carries that, as Preview moves a selection's pixels; anywhere else it
    /// draws a rectangle that replaces the selection, adds to it or takes
    /// from it. Shift squares the rectangle.
    private func continuePixelSelectionDrag(to point: CGPoint, modifiers: ScreenshotSupport.DragModifiers) {
        guard let draw = pixelDraw else { return }
        if draw == .move {
            pixelDraw = nil
            guard liftPixelSelection(cutting: true) else { return }
            // The lift is this drag's undo step; the move joins it.
            gestureTool = .select
            pressedID = selectedID
            dragRegistered = true
            moveOrigins = selectedIndexes.map { annotations[$0] }
            continueSelectDrag(to: point)
            return
        }
        let rect = ScreenshotSupport.selectionRect(from: dragStart, to: point, square: modifiers.shift)
        pixelSelection = draw == .replace
            ? ScreenshotPixelSelection(rect: rect, in: imageSize)
            : ScreenshotPixelSelection.combining(pixelSelectionBase, with: rect,
                                                 subtracting: draw == .subtract, in: imageSize)
    }

    /// Shift or Option went down or up mid-drag: the drag reshapes at once,
    /// without waiting for the pointer to move.
    func dragModifiersChanged(_ modifiers: ScreenshotSupport.DragModifiers) {
        guard let lastDragPoint, modifiers != dragModifiers else { return }
        continueDrag(to: lastDragPoint, modifiers: modifiers)
    }

    private func continueSelectDrag(to point: CGPoint) {
        if let anchor = textSelectionAnchor {
            selectedWordIndexes = ScreenshotSupport.wordSelection(
                anchor: anchor, current: point, boxes: textWords.map(\.rect))
            return
        }
        if let base = marqueeBase {
            let marquee = ScreenshotSupport.selectionRect(from: dragStart, to: point)
            marqueeRect = marquee
            let touched = marks(touching: marquee)
            let picked = base.union(touched)
            selectGroup(picked, primary: annotations.last { touched.contains($0.id) }?.id
                        ?? selectedID.flatMap { picked.contains($0) ? $0 : nil })
            return
        }
        if let handle = activeHandle {
            guard let selectedID,
                  let index = annotations.firstIndex(where: { $0.id == selectedID }) else { return }
            if !dragRegistered {
                registerUndo()
                dragRegistered = true
            }
            if annotations[index].points.count >= 2 {
                var points = movePoints
                let moving = handle == .topLeft ? 0 : 1
                points[moving] = dragModifiers.shift
                    ? ScreenshotSupport.angleSnappedPoint(point, from: movePoints[1 - moving])
                    : point
                annotations[index].points = points
            } else {
                annotations[index].rect = annotations[index].tool == .image
                    ? ScreenshotCanvasSupport.resizedImageRect(moveOrigin, handle: handle, point: point)
                    : ScreenshotSupport.resizedRect(moveOrigin, dragging: handle, to: point,
                                                    keepingAspect: dragModifiers.shift)
            }
            return
        }
        guard let pressedID, annotations.contains(where: { $0.id == pressedID }) else { return }
        if !dragRegistered {
            registerUndo()
            dragRegistered = true
            if !selectedIDs.contains(pressedID), let pressed = annotations.first(where: { $0.id == pressedID }) {
                // A Shift-drag on an unpicked mark copies just that mark.
                self.selectedID = nil
                syncControls(to: pressed)
                self.selectedID = pressedID
            }
            if copiesOnMove { copySelectionInPlace() }
            moveOrigins = selectedIndexes.map { annotations[$0] }
        }
        var delta = CGPoint(x: point.x - dragStart.x, y: point.y - dragStart.y)
        if dragModifiers.shift { delta = ScreenshotSupport.axisConstrainedDelta(delta) }
        for origin in moveOrigins {
            guard let index = annotations.firstIndex(where: { $0.id == origin.id }) else { continue }
            // An image layer keeps whole pixels, so it still exports pixel for pixel.
            annotations[index] = origin.offsetBy(dx: delta.x, dy: delta.y)
        }
    }

    /// Puts a copy of every picked mark just above it and picks the copies,
    /// so the copies are what move and the originals stay exactly put.
    private func copySelectionInPlace() {
        var copies: [UUID: UUID] = [:]
        for source in selectedIndexes.map({ annotations[$0] }) {
            guard let index = annotations.firstIndex(where: { $0.id == source.id }) else { continue }
            let copy = source.copy()
            annotations.insert(copy, at: index + 1)
            copies[source.id] = copy.id
        }
        if annotations.contains(where: { $0.tool == .counter && copies.values.contains($0.id) }) {
            annotations = ScreenshotSupport.renumberingCounters(annotations)
        }
        selectGroup(Set(copies.values), primary: selectedID.flatMap { copies[$0] })
    }

    /// Picks several marks at once. `primary` is the one the bar shows; a
    /// missing one falls to the topmost picked mark.
    private func selectGroup(_ ids: Set<UUID>, primary: UUID?) {
        let present = ids.filter { id in annotations.contains { $0.id == id } }
        let lead = primary.flatMap { present.contains($0) ? $0 : nil }
            ?? annotations.last { present.contains($0.id) }?.id
        if lead != selectedID {
            selectedID = nil
            if let lead, let mark = annotations.first(where: { $0.id == lead }) { syncControls(to: mark) }
            selectedID = lead
        }
        if selectedIDs != present { selectedIDs = present }
    }

    /// Adds a mark to the picked ones, or drops it when it is picked.
    private func toggleSelection(_ id: UUID) {
        var picked = selectedIDs
        if picked.remove(id) == nil {
            picked.insert(id)
            selectGroup(picked, primary: id)
        } else {
            selectGroup(picked, primary: selectedID == id ? nil : selectedID)
        }
    }

    /// Every mark on the capture, as ⌘A picks them.
    func selectAll() {
        guard !annotations.isEmpty else { return }
        clearTextSelection()
        editingTextID = nil
        selectGroup(Set(annotations.map(\.id)), primary: selectedID)
    }

    /// The marks a marquee touches: a line or stroke where it crosses the
    /// box, anything else where its box overlaps.
    func marks(touching marquee: CGRect) -> Set<UUID> {
        Set(annotations.filter { mark in
            switch mark.tool {
            case .arrow, .line, .freehand:
                guard let first = mark.points.first else { return false }
                if mark.points.count == 1 { return marquee.contains(first) }
                return zip(mark.points, mark.points.dropFirst()).contains {
                    ScreenshotSupport.segment($0, $1, intersects: marquee)
                }
            case .counter:
                let radius = ScreenshotSupport.counterDiameter(for: mark.renderReferenceSize ?? imageSize,
                                                               scale: 1) / 2
                return CGRect(x: mark.rect.midX - radius, y: mark.rect.midY - radius,
                              width: radius * 2, height: radius * 2).intersects(marquee)
            default:
                return mark.rect.standardized.intersects(marquee)
            }
        }.map(\.id))
    }

    /// `isTap` is decided by the view in screen points, so a click stays a
    /// click at any zoom level; deciding it here in image pixels made taps
    /// on zoomed-out Retina captures read as drags (the text tool bug).
    func endDrag(at point: CGPoint, isTap: Bool) {
        defer {
            draftID = nil
            activeHandle = nil
            cropResizeOrigin = nil
            cropMoveOrigin = nil
            cropSelectionOrigin = nil
            cropLoupePoint = nil
            dragRegistered = false
            copiesOnMove = false
            pressedID = nil
            moveOrigins = []
            marqueeBase = nil
            marqueeRect = nil
            editingSelectedAnnotation = false
            lastDragPoint = nil
            dragModifiers = ScreenshotSupport.DragModifiers()
            pressCommittedText = false
            pixelDraw = nil
            pixelSelectionBase = nil
        }
        if editingSelectedAnnotation {
            finishSelectDrag(at: point, isTap: isTap)
            return
        }
        switch gestureTool {
        case .text:
            guard isTap else { return }
            if selectExistingAnnotation(at: point) || pressCommittedText { return }
            var annotation = ScreenshotSupport.Annotation(
                tool: .text, color: toolStyles[.text].color, stroke: toolStyles[.text].stroke,
                textSize: toolStyles.textSize, textStyle: toolStyles.textStyle)
            annotation.rect = ScreenshotRenderer.textBounds("", at: point, textSize: toolStyles.textSize,
                                                            scale: scale, style: toolStyles.textStyle)
            annotations.append(annotation)
            newTextID = annotation.id
            selectedID = annotation.id
            editingTextID = annotation.id
        case .sticker:
            guard isTap else { return }
            if selectExistingAnnotation(at: point) || pressCommittedText { return }
            registerUndo()
            let bounds = CGRect(origin: .zero, size: imageSize)
            let side = ScreenshotSupport.stickerSide(for: imageSize, scale: scale)
            let annotation = ScreenshotSupport.Annotation(
                tool: .sticker,
                rect: ScreenshotSupport.stickerRect(centeredAt: point,
                                                     side: side,
                                                     within: bounds),
                text: toolStyles.sticker.rawValue,
                color: toolStyles[.sticker].color,
                stroke: toolStyles[.sticker].stroke)
            annotations.append(annotation)
            selectedID = annotation.id
        case .counter:
            guard isTap else { return }
            if selectExistingAnnotation(at: point) || pressCommittedText { return }
            registerUndo()
            let annotation = ScreenshotSupport.Annotation(
                tool: .counter,
                rect: CGRect(x: point.x, y: point.y, width: 0, height: 0),
                color: toolStyles[.counter].color, stroke: toolStyles[.counter].stroke, number: 1)
            annotations.append(annotation)
            annotations = ScreenshotSupport.renumberingCounters(annotations)
            selectedID = annotation.id
        case .arrow, .line, .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight, .freehand:
            if let draftID { finishDrawing(draftID, isTap: isTap) }
            if isTap { _ = selectExistingAnnotation(at: point) }
        case .expandCanvas:
            if expansionRejected {
                NSSound.beep()
            } else if let draft = expansionDraft, draft.size != imageSize {
                if !commitCanvasExpansion(to: draft) { NSSound.beep() }
            }
            cancelCanvasExpansion()
        case .image:
            break
        case .select:
            finishSelectDrag(at: point, isTap: isTap)
        case .crop:
            if isTap, let origin = cropSelectionOrigin {
                cropDraft = origin
            }
        case .marquee:
            // A click inside the selection keeps it; any other plain click
            // clears it. A Shift or Option click leaves it as it was.
            guard isTap, let draw = pixelDraw, draw != .move else { return }
            pixelSelection = draw == .replace ? nil : pixelSelectionBase
        }
    }

    /// A click only selects. It must leave both directions of history intact.
    private func finishDrawing(_ id: UUID, isTap: Bool) {
        if isTap {
            annotations.removeAll { $0.id == id }
        } else {
            registerUndo(excluding: id)
            selectedID = id
        }
    }

    /// The visible selection remains directly editable after creation. A new
    /// tool or a gesture outside it ends that priority and creates normally.
    /// Without the interior, an area mark answers only at its handles and edge.
    func selectedAnnotationOwns(_ point: CGPoint, includingInterior: Bool = true) -> Bool {
        if selectedIDs.count > 1 {
            return hitTest(point, includeShapeInteriors: includingInterior).map(selectedIDs.contains) ?? false
        }
        guard let selectedID,
              let selected = annotations.first(where: { $0.id == selectedID })
        else { return false }
        let tolerance = 12 * scale
        if selected.tool.resizesWithHandles,
           (selected.tool == .image
                ? ScreenshotCanvasSupport.imageHandle(at: point, rect: selected.rect, tolerance: tolerance)
                : ScreenshotSupport.handle(at: point, rect: selected.rect, tolerance: tolerance)) != nil {
            return true
        }
        if selected.points.prefix(2).contains(where: {
            hypot(point.x - $0.x, point.y - $0.y) < tolerance
        }) {
            return true
        }
        return hitTest(point, includeShapeInteriors: includingInterior) == selectedID
    }

    private func finishSelectDrag(at point: CGPoint, isTap: Bool) {
        textSelectionAnchor = nil
        guard isTap, !dragRegistered else { return }
        let hitID = hitTest(point)
        if copiesOnMove {
            // A Shift-click adds or drops a mark and leaves the rest picked.
            if let hitID { toggleSelection(hitID) }
            return
        }
        self.selectedID = nil
        if let hitID, let hit = annotations.first(where: { $0.id == hitID }) {
            syncControls(to: hit)
            self.selectedID = hitID
            editingTextID = hit.tool == .text ? hitID : nil
            clearTextSelection()
        } else if let word = wordIndex(at: point) {
            selectedWordIndexes = [word]
        } else {
            clearTextSelection()
        }
    }

    /// A click on an existing mark always means "edit this", even while a
    /// creation tool is active, and that tool stays active: the mark is
    /// picked and editable, and the next drag elsewhere draws again. Real
    /// drags still create with the active tool. Sticker selection updates
    /// the style picker without mutating the mark; text enters its inline
    /// editor immediately.
    @discardableResult
    private func selectExistingAnnotation(at point: CGPoint) -> Bool {
        guard let hitID = hitTest(point, includeShapeInteriors: false),
              let hit = annotations.first(where: { $0.id == hitID })
        else {
            selectedID = nil
            return false
        }
        self.selectedID = nil
        syncControls(to: hit)
        selectedID = hitID
        editingTextID = hit.tool == .text ? hitID : nil
        clearTextSelection()
        return true
    }

    private func updateDraft(_ mutate: (inout ScreenshotSupport.Annotation) -> Void) {
        guard let draftID,
              let index = annotations.firstIndex(where: { $0.id == draftID })
        else { return }
        mutate(&annotations[index])
    }

    /// `includeShapeInteriors: false` is the creation-tap variant: area
    /// shapes (boxes, ellipses, highlights, censors) only answer near their
    /// edge, so their inside stays free for placing a new text, sticker or
    /// counter — the tap that used to create one there must keep doing so.
    func hitTest(_ point: CGPoint, includeShapeInteriors: Bool = true) -> UUID? {
        let tolerance = 10 * scale
        for annotation in annotations.reversed() {
            switch annotation.tool {
            case .arrow, .line:
                guard annotation.points.count >= 2 else { continue }
                if ScreenshotSupport.distance(from: point,
                                              toSegment: annotation.points[0],
                                              annotation.points[1])
                    <= tolerance + annotation.stroke.width * scale / 2 {
                    return annotation.id
                }
            case .freehand:
                for pathPoint in annotation.points
                where hypot(point.x - pathPoint.x, point.y - pathPoint.y) <= tolerance {
                    return annotation.id
                }
            case .counter:
                let radius = ScreenshotSupport.counterDiameter(for: annotation.renderReferenceSize ?? imageSize, scale: 1) / 2
                if hypot(point.x - annotation.rect.midX, point.y - annotation.rect.midY)
                    <= radius + 4 * scale {
                    return annotation.id
                }
        case .rect, .ellipse, .highlight, .pixelate, .redact, .spotlight:
                let outer = annotation.rect.insetBy(dx: -tolerance / 2, dy: -tolerance / 2)
                guard outer.contains(point) else { continue }
                if includeShapeInteriors {
                    return annotation.id
                }
                // Edge ring only: a shape too small to have a meaningful
                // interior stays fully tappable.
                let inner = annotation.rect.insetBy(dx: tolerance, dy: tolerance)
                if inner.isEmpty || inner.width <= 0 || inner.height <= 0
                    || !inner.contains(point) {
                    return annotation.id
                }
            case .image:
                if includeShapeInteriors,
                   annotation.rect.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(point) {
                    return annotation.id
                }
            case .text, .sticker:
                if annotation.rect.insetBy(dx: -tolerance / 2, dy: -tolerance / 2)
                    .contains(point) {
                    return annotation.id
                }
            case .select, .crop, .expandCanvas, .marquee:
                continue
            }
        }
        return nil
    }

    func cancelCanvasExpansion() {
        expansionDraft = nil
        expansionHandle = nil
        expansionStartPoint = nil
        expansionRejected = false
    }

    /// Escape backs out of Expand canvas the way it backs out of crop: a drag
    /// in progress is dropped first, then the tool itself is left, so the
    /// editor only closes once there is nothing left to leave.
    func leaveCanvasExpansion() {
        if expansionDraft != nil || expansionRejected {
            cancelCanvasExpansion()
        } else {
            tool = .select
        }
    }

    // MARK: - Edits

    func deleteSelected() {
        let picked = selectedIDs
        guard annotations.contains(where: { picked.contains($0.id) }) else { return }
        registerUndo()
        annotations.removeAll { picked.contains($0.id) }
        annotations = ScreenshotSupport.renumberingCounters(annotations)
        self.selectedID = nil
        editingTextID = nil
        if let newTextID, picked.contains(newTextID) { self.newTextID = nil }
    }

    /// Moves the selection by a step in points, as the arrow keys do. Held
    /// or repeated presses share one undo step until they pause. False when
    /// nothing is selected, so the key can do its usual job.
    @discardableResult
    func nudgeSelected(by step: CGVector,
                       now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        let indexes = selectedIndexes
        guard !indexes.isEmpty else { return false }
        registerCoalescedUndo("nudge " + indexes.map { annotations[$0].id.uuidString }.joined(separator: ","),
                              now: now)
        for index in indexes {
            annotations[index] = annotations[index].offsetBy(dx: step.dx * scale, dy: step.dy * scale)
        }
        flashPositionReadout()
        return true
    }

    /// Shows the position readout and hides it once nudging pauses.
    private func flashPositionReadout() {
        showsPositionReadout = true
        positionReadoutHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in self?.showsPositionReadout = false }
        positionReadoutHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: hide)
    }

    /// Moves the selected annotation one step through the drawing order, so a
    /// box drawn last can sit behind text written first. Counters are numbered
    /// by their place in the array, so moving one past another renumbers both,
    /// the same way deleting one already does. A group keeps its order.
    func moveSelected(_ move: ScreenshotSupport.LayerMove) {
        guard let selectedID, selectedIDs.count == 1 else { return }
        let reordered = ScreenshotSupport.reordering(annotations, moving: selectedID, move)
        guard reordered.map(\.id) != annotations.map(\.id) else { return }
        registerUndo()
        annotations = ScreenshotSupport.renumberingCounters(reordered)
    }

    /// Marks copied from the right-click menu, shared by every editor. They
    /// paste only while the system clipboard is unchanged since the copy,
    /// so copying something newer elsewhere wins on the next paste.
    private static var copiedMarks: (annotations: [ScreenshotSupport.Annotation], changeCount: Int)?

    /// How far a duplicate or a repeated paste lands from its source.
    private var duplicateOffset: CGFloat { 16 * scale }

    var hasCopiedMark: Bool {
        guard let copied = Self.copiedMarks, !copied.annotations.isEmpty else { return false }
        return copied.changeCount == NSPasteboard.general.changeCount
    }

    func copySelectedMark() {
        let picked = selectedIndexes.map { annotations[$0] }
        guard !picked.isEmpty else { return }
        Self.copiedMarks = (picked, NSPasteboard.general.changeCount)
        Self.copiedPixels = nil
    }

    /// Pastes the copied marks centred on `point`, or beside where they
    /// were copied from. Each paste makes new marks; the copy stays for the
    /// next.
    @discardableResult
    func pasteCopiedMark(at point: CGPoint? = nil) -> Bool {
        guard hasCopiedMark, let sources = Self.copiedMarks?.annotations else { return false }
        let bounds = CGRect(origin: .zero, size: imageSize)
        let centers = sources.map(\.center)
        let center = CGPoint(x: (centers.map(\.x).min()! + centers.map(\.x).max()!) / 2,
                             y: (centers.map(\.y).min()! + centers.map(\.y).max()!) / 2)
        var target = point ?? CGPoint(x: center.x + duplicateOffset, y: center.y + duplicateOffset)
        // Another editor's canvas can be smaller; the marks land on this one.
        target.x = min(max(target.x, bounds.minX), bounds.maxX)
        target.y = min(max(target.y, bounds.minY), bounds.maxY)
        let pasted = sources.map { $0.copy().offsetBy(dx: target.x - center.x, dy: target.y - center.y) }
        if point == nil {
            // Pasting again cascades instead of stacking on the last paste.
            Self.copiedMarks?.annotations = pasted
        }
        insertMarks(pasted.map { ($0, nil) })
        return true
    }

    func duplicateSelected() {
        let picked = selectedIndexes.map { annotations[$0] }
        guard !picked.isEmpty else { return }
        insertMarks(picked.map { ($0.copy().offsetBy(dx: duplicateOffset, dy: duplicateOffset), $0.id) },
                    primary: selectedID.flatMap { id in picked.firstIndex { $0.id == id } })
    }

    /// Adds marks as one undo step and picks them: each directly above the
    /// mark it was made from, or on top of everything. `primary` is the
    /// index of the one the bar shows; without it, the last.
    private func insertMarks(_ marks: [(mark: ScreenshotSupport.Annotation, above: UUID?)],
                             primary: Int? = nil) {
        guard !marks.isEmpty else { return }
        registerUndo()
        clearTextSelection()
        editingTextID = nil
        for (mark, source) in marks {
            if let source, let index = annotations.firstIndex(where: { $0.id == source }) {
                annotations.insert(mark, at: index + 1)
            } else {
                annotations.append(mark)
            }
        }
        if marks.contains(where: { $0.mark.tool == .counter }) {
            annotations = ScreenshotSupport.renumberingCounters(annotations)
        }
        let lead = marks[primary ?? marks.count - 1].mark.id
        selectedID = nil
        selectGroup(Set(marks.map(\.mark.id)), primary: lead)
    }

    /// Selection for a right-click: the picked marks keep it where they own
    /// the point, otherwise the mark under the point, or none.
    func selectForContextMenu(at point: CGPoint) {
        if selectedAnnotationOwns(point) { return }
        clearTextSelection()
        guard let hitID = hitTest(point),
              let hit = annotations.first(where: { $0.id == hitID }) else {
            selectedID = nil
            return
        }
        selectedID = nil
        syncControls(to: hit)
        selectedID = hitID
    }

    private var trimmedEditingText: String {
        editingText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasPendingTextChanges: Bool {
        guard let editingTextID,
              let annotation = annotations.first(where: { $0.id == editingTextID }) else { return false }
        return trimmedEditingText != annotation.text
    }

    func commitText(_ id: UUID) {
        guard editingTextID == id,
              let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = trimmedEditingText
        editingTextID = nil
        let isNew = newTextID == id
        if isNew, trimmed.isEmpty {
            annotations.remove(at: index)
            if selectedID == id { selectedID = nil }
            newTextID = nil
            refreshDirtyState()
            return
        }
        guard annotations[index].text != trimmed else {
            newTextID = nil
            return
        }
        registerUndo(excluding: isNew ? id : nil)
        guard !trimmed.isEmpty else {
            annotations.remove(at: index)
            if selectedID == id { selectedID = nil }
            return
        }
        annotations[index].text = trimmed
        annotations[index].rect = ScreenshotRenderer.textBounds(
            trimmed,
            at: annotations[index].rect.origin,
            textSize: annotations[index].textSize,
            scale: scale,
            style: annotations[index].textStyle)
        newTextID = nil
    }

    func applyCrop() {
        guard let draft = cropDraft else {
            tool = .select
            return
        }
        let cropRect = ScreenshotSupport.pixelSnappedCropRect(
            draft,
            within: CGRect(origin: .zero, size: imageSize))
        guard cropRect != CGRect(origin: .zero, size: imageSize),
              cropRect.width >= 8, cropRect.height >= 8,
              let crop = baseImage.cropping(to: cropRect)
        else {
            tool = .select
            return
        }
        // The crop keeps its own pixels, so the frame it came from can go.
        replaceWithCrop(ScreenshotSupport.independentImage(crop) ?? crop, from: cropRect)
        tool = .select
    }

    /// Makes `cropped`, the part of the capture at `cropRect`, the capture,
    /// with every mark and recognized word moved along with it. One undo step.
    private func replaceWithCrop(_ cropped: CGImage, from cropRect: CGRect) {
        registerUndo()
        let previousImage = baseImage
        baseImage = cropped
        pixelated = [:]
        softBlurred = [:]
        clearTextSelection()
        let croppedBounds = CGRect(origin: .zero, size: CGSize(width: cropped.width,
                                                               height: cropped.height))
        textWords = textWords.compactMap { word in
            let moved = word.rect.offsetBy(dx: -cropRect.minX, dy: -cropRect.minY)
            guard moved.intersects(croppedBounds) else { return nil }
            return ScreenshotSupport.RecognizedWord(text: word.text, rect: moved, line: word.line)
        }
        // Moved runs still cover the cropped capture's text, including what
        // the words alone miss, and stay once it is read again. If the old
        // one was never read, text only areas keep waiting for recognition.
        let previousCarried = carriedRuns[ObjectIdentifier(previousImage)]
        textRuns = ScreenshotSupport.croppedRuns(textRuns, by: cropRect)
        if let carried = textRuns ?? ScreenshotSupport.croppedRuns(previousCarried, by: cropRect), !carried.isEmpty {
            carriedRuns[ObjectIdentifier(cropped)] = carried
        }
        pruneCarriedRuns()
        annotations = annotations.map { annotation in
            var moved = annotation
            moved.rect = annotation.rect.offsetBy(dx: -cropRect.minX, dy: -cropRect.minY)
            moved.points = annotation.points.map {
                CGPoint(x: $0.x - cropRect.minX, y: $0.y - cropRect.minY)
            }
            return moved
        }
        ensureBlurSamplesForAnnotations()
        cropDraft = nil
        selectedID = nil
        pixelSelection = nil
        recognizeText()
        recognizeQRCodes()
    }

    // MARK: - Pixel selection

    /// Pixels copied from a selection in any editor, kept while the system
    /// clipboard still holds them, so a paste lands where they came from.
    private final class CopiedPixels {
        let image: CGImage
        var rect: CGRect
        /// The capture they came from, while it is still the one shown.
        weak var source: CGImage?
        let changeCount: Int
        init(image: CGImage, rect: CGRect, source: CGImage, changeCount: Int) {
            self.image = image
            self.rect = rect
            self.source = source
            self.changeCount = changeCount
        }
    }
    private static var copiedPixels: CopiedPixels?

    func clearPixelSelection() {
        pixelSelection = nil
    }

    /// The whole capture, as ⌘A selects it with the selection tool.
    func selectAllPixels() {
        selectedID = nil
        pixelSelection = ScreenshotPixelSelection.all(in: imageSize)
    }

    /// Every pixel the selection leaves out; with none, the whole capture.
    func invertPixelSelection() {
        selectedID = nil
        pixelSelection = pixelSelection.map { $0.inverting() } ?? ScreenshotPixelSelection.all(in: imageSize)
    }

    /// What the canvas shows, marks included, at the capture's size.
    private func visibleComposite() -> CGImage? {
        ensureBlurSamplesForAnnotations()
        return ScreenshotRenderer.renderComposite(baseImage: baseImage, annotations: annotations,
                                                  blurSources: blurSources, scale: scale,
                                                  annotationShadowsEnabled: annotationShadowsEnabled,
                                                  spotlightDimStrength: spotlightDimStrength)
    }

    /// The selected pixels as the canvas shows them, cut to the selection's
    /// box and transparent outside it, with where that box sits.
    func selectedPixels() -> (image: CGImage, rect: CGRect)? {
        guard let selection = pixelSelection,
              let image = visibleComposite().flatMap(selection.copy(of:)) else { return nil }
        return (image, selection.boundingBox)
    }

    /// Notes pixels just written to the clipboard, so ⌘V puts them back in
    /// place rather than reading the clipboard's picture into the middle.
    func rememberCopiedPixels(_ image: CGImage, rect: CGRect, changeCount: Int) {
        Self.copiedPixels = CopiedPixels(image: image, rect: rect, source: baseImage, changeCount: changeCount)
        Self.copiedMarks = nil
    }

    var hasCopiedPixels: Bool {
        Self.copiedPixels?.changeCount == NSPasteboard.general.changeCount
    }

    /// Makes every selected pixel of the capture transparent, as Delete does
    /// with a selection, and drops the marks wholly inside it, which the
    /// canvas showed as part of those pixels. The selection stays. One undo
    /// step; false when there is nothing to clear.
    @discardableResult
    func erasePixelSelection() -> Bool {
        guard let selection = pixelSelection, let cleared = selection.clearing(baseImage) else { return false }
        registerUndo()
        // A spotlight lights its part and dims the rest, so it stays.
        annotations.removeAll { $0.tool != .spotlight && selection.covers($0.bounds) }
        annotations = ScreenshotSupport.renumberingCounters(annotations)
        selectedID = nil
        editingTextID = nil
        baseImage = cleared
        pixelated = [:]
        softBlurred = [:]
        ensureBlurSamplesForAnnotations()
        return true
    }

    /// Puts the selected pixels, as the canvas shows them, into a new image
    /// layer exactly where they were, picked and ready to drag; `cutting`
    /// also clears them from under it, as dragging a selection does. One
    /// undo step. The selection gives way to the layer.
    @discardableResult
    func liftPixelSelection(cutting: Bool) -> Bool {
        guard let pixels = selectedPixels() else { return false }
        if cutting {
            guard erasePixelSelection() else { return false }
        } else {
            registerUndo()
        }
        let layer = ScreenshotSupport.Annotation(tool: .image, rect: pixels.rect,
                                                 imageAsset: ScreenshotSupport.ImageAsset(image: pixels.image))
        annotations.append(layer)
        pixelSelection = nil
        clearTextSelection()
        editingTextID = nil
        selectedID = layer.id
        return true
    }

    /// Pastes pixels copied from a selection as an image layer where they
    /// were copied from, or a step aside while the originals or an earlier
    /// paste still sit exactly there, picked and ready to drag. False when
    /// the clipboard has moved on since the copy.
    @discardableResult
    func pasteCopiedPixels() -> Bool {
        guard hasCopiedPixels, let copied = Self.copiedPixels else { return false }
        let bounds = CGRect(origin: .zero, size: imageSize)
        var rect = copied.rect
        if !rect.intersects(bounds) {
            // Another editor's capture can be smaller; the layer lands on this one.
            rect = ScreenshotCanvasSupport.fittedImageRect(copied.image, canvas: imageSize)
        }
        func occupied(_ candidate: CGRect) -> Bool {
            (copied.source === baseImage && candidate == copied.rect)
                || annotations.contains { $0.tool == .image && $0.rect == candidate }
        }
        var steps = 0
        while occupied(rect), steps < 64 {
            rect = rect.offsetBy(dx: duplicateOffset, dy: duplicateOffset)
            steps += 1
        }
        let layer = ScreenshotSupport.Annotation(tool: .image, rect: rect,
                                                 imageAsset: ScreenshotSupport.ImageAsset(image: copied.image))
        registerUndo()
        clearTextSelection()
        editingTextID = nil
        pixelSelection = nil
        if tool != .marquee { tool = .select }
        annotations.append(layer)
        selectedID = layer.id
        return true
    }

    /// Crops the capture to the selection's box, as ⌘K does in Preview; a
    /// selection that does not fill its box leaves the rest transparent.
    /// One undo step. False when the crop would change nothing.
    @discardableResult
    func cropToPixelSelection() -> Bool {
        guard let selection = pixelSelection else { return false }
        let box = selection.boundingBox
        let whole = box == CGRect(origin: .zero, size: imageSize)
        if selection.isRectangle {
            guard !whole, let crop = baseImage.cropping(to: box) else { return false }
            replaceWithCrop(ScreenshotSupport.independentImage(crop) ?? crop, from: box)
        } else {
            guard let shaped = selection.copy(of: baseImage) else { return false }
            replaceWithCrop(shaped, from: box)
        }
        return true
    }

    // MARK: - Output

    func exportImage(withBackdrop: Bool = true) -> ScreenshotRenderer.Export? {
        ensureBlurSamplesForAnnotations()
        let downscale = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotDownscale)
        return ScreenshotRenderer.renderExport(
            baseImage: baseImage,
            annotations: annotations,
            blurSources: blurSources,
            scale: scale,
            annotationShadowsEnabled: annotationShadowsEnabled,
            watermark: watermarkStyle,
            watermarkImage: watermarkImage,
            style: backdropStyle.sanitized(),
            fill: withBackdrop ? backdropFill : .none,
            downscaleTo1x: downscale,
            spotlightDimStrength: spotlightDimStrength)
    }

    /// Makes the sample a blur area of this style and level paints from, and
    /// says whether it is there. Erasing reads the capture and needs none.
    @discardableResult
    private func ensureBlurSample(_ style: ScreenshotSupport.BlurStyleID, level: Int) -> Bool {
        switch style {
        case .pixelate:
            if pixelated[level] == nil {
                pixelated[level] = ScreenshotRenderer.pixelatedImage(from: baseImage, level: level)
            }
            return pixelated[level] != nil
        case .blur:
            if softBlurred[level] == nil {
                softBlurred[level] = ScreenshotRenderer.softBlurredImage(from: baseImage, level: level)
            }
            return softBlurred[level] != nil
        case .erase:
            return true
        }
    }

    /// Keeps a sample for each style and level in use and drops the rest.
    private func ensureBlurSamplesForAnnotations() {
        let mosaicLevels = ScreenshotSupport.mosaicLevels(for: annotations)
        let softBlurLevels = ScreenshotSupport.softBlurLevels(for: annotations)
        pixelated = pixelated.filter { mosaicLevels.contains($0.key) }
        softBlurred = softBlurred.filter { softBlurLevels.contains($0.key) }
        for level in mosaicLevels { ensureBlurSample(.pixelate, level: level) }
        for level in softBlurLevels { ensureBlurSample(.blur, level: level) }
    }
}

// MARK: - Window controller

/// Hosts one editor window per capture and owns everything with a side
/// effect: clipboard, files, pins, text recognition and the close-confirm.
final class ScreenshotEditorController: NSObject, NSWindowDelegate {
    let model: ScreenshotEditorModel
    let sourceFormat: MediaImageFormat
    private var window: NSWindow?
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var pointerMonitor: Any?
    private var contextMenuMonitor: Any?
    private var modifierMonitor: Any?

    var protectedWindowIDs: Set<CGWindowID> {
        guard let window, window.isVisible, window.windowNumber > 0 else { return [] }
        return [CGWindowID(window.windowNumber)]
    }
    private var strings: ScreenshotFeatureStrings {
        FeatureStrings.screenshot(L10n.shared.language)
    }

    init(capture: ScreenshotSelectionController.Capture) {
        model = ScreenshotEditorModel(image: capture.image, scale: capture.scale)
        sourceFormat = capture.sourceFormat
        super.init()
    }

    func show() {
        // The editor opens on the laptop's own display whenever it is in
        // use, wherever the capture was taken; otherwise where the pointer is.
        let screen = NSScreen.builtIn?.visibleFrame ?? NSScreen.pointerVisibleFrame
        let minimumSize = ScreenshotSupport.editorMinimumContentSize(visibleSize: screen.size)
        // The hosting view rewrites the window's size limits on its first
        // layout pass, so a contentMinSize set on the window is silently
        // lost. Declare the minimum on the hosted view and track just that:
        // the hosting controller then maintains contentMinSize itself.
        let content = ScreenshotEditorView(model: model, controller: self)
            .frame(minWidth: minimumSize.width, minHeight: minimumSize.height)
        let host = NSHostingController(rootView: content)
        host.sizingOptions = [.minSize]
        let window = NSWindow(contentViewController: host)
        // One continuous surface: the canvas fills the window and the
        // controls float over it, so the editor reads as a single object.
        window.title = strings.editorTitle
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // Keep the editor dark so canvas contrast and popovers stay consistent.
        window.appearance = NSAppearance(named: .darkAqua)
        // Content drags edit annotations. Only the title strip moves the window.
        window.isMovableByWindowBackground = false
        window.isReleasedWhenClosed = false
        window.delegate = self
        // No .moveToActiveSpace: with separate Spaces per display, the
        // active Space can be on another display (even a virtual one), and
        // joining it drags the window off the laptop's screen.
        window.collectionBehavior = [.fullScreenAuxiliary]

        // Chrome must equal the view's designed margins exactly (rail 64 +
        // sides, action band above, style band below), so a fresh window
        // opens with zero leftover stage around the capture.
        let contentSize = ScreenshotSupport.editorContentSize(
            imagePointSize: model.pointSize,
            visibleSize: screen.size)
        window.setContentSize(contentSize)
        // Placed by hand: center() would pick the display holding the
        // keyboard, which can be one nobody is looking at.
        let placeOnScreen = { [weak window] in
            guard let window else { return }
            window.setFrameOrigin(ScreenshotSupport.editorWindowOrigin(
                windowSize: window.frame.size, visibleFrame: screen))
        }
        placeOnScreen()

        self.window = window
        installKeyMonitor()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        // macOS can still hand a new window to the Space of the display that
        // has the keyboard. Put it back if it left the chosen display.
        let keepOnScreen = { [weak window] in
            guard let window, !screen.intersects(window.frame) else { return }
            placeOnScreen()
        }
        keepOnScreen()
        DispatchQueue.main.async(execute: keepOnScreen)
        // Let the window appear before starting competing Vision workloads.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window?.isVisible == true else { return }
            self.model.recognizeText()
            self.model.recognizeQRCodes()
        }
    }

    func close() {
        window?.close()
    }

    /// Closes without the discard confirmation used by the titlebar button.
    func discardAndClose() {
        window?.close()
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window,
                  ScreenshotSupport.editorOwnsKeyEvent(
                    eventWindowNumber: event.windowNumber,
                    editorWindowNumber: window.windowNumber,
                    editorIsKey: window.isKeyWindow)
            else { return event }
            // The recorder owns every key, including editor commands.
            if ShortcutCapture.isCapturing { return event }
            // While a text field edits, every key belongs to it.
            if window.firstResponder is NSText || self.model.editingTextID != nil {
                return event
            }
            return self.handleKey(event) ? nil : event
        }
        // A stroke, a slider or the drag-out handle can draw a select-to-copy
        // utility's posted ⌘C; see `ScreenshotSupport.editorIgnoresPostedCopy`.
        pointerMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            if let self, let window = self.window, event.windowNumber == window.windowNumber {
                self.model.notePointerActivity()
            }
            return event
        }
        // A right-click or Control-click on the canvas opens the mark menu.
        contextMenuMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.rightMouseDown, .leftMouseDown]) { [weak self] event in
            guard let self, let window = self.window, event.windowNumber == window.windowNumber,
                  event.type == .rightMouseDown
                    || event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control,
                  self.showMarkMenu(for: event, in: window)
            else { return event }
            return nil
        }
        // Shift and Option reshape a drag the moment they change.
        modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            guard let self, let window = self.window, window.isKeyWindow else { return event }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            self.model.dragModifiersChanged(ScreenshotSupport.DragModifiers(
                shift: flags.contains(.shift), option: flags.contains(.option)))
            self.model.commandKeyChanged(flags.contains(.command))
            return event
        }
        // Control-scroll adjusts canvas zoom.
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, let window = self.window,
                  ScreenshotSupport.editorOwnsKeyEvent(
                    eventWindowNumber: event.windowNumber,
                    editorWindowNumber: window.windowNumber,
                    editorIsKey: window.isKeyWindow),
                  event.modifierFlags.contains(.control)
            else { return event }
            let delta = event.scrollingDeltaY
            guard delta != 0 else { return nil }
            let clamped = max(-24, min(24, delta))
            self.model.adjustZoom(by: 1 + clamped * 0.014)
            return nil
        }
    }

    /// Reads and decodes the clipboard image on the shared pasteboard lane,
    /// as opening the clipboard image in the editor does: the read can race
    /// with the clipboard history poll, data another app only promised can
    /// keep it waiting, and a large photo copied in Finder takes a while to
    /// decode. The paste lands only while this editor is still open.
    private func pasteImageFromClipboard() {
        GeneralPasteboardAccess.shared.async({
            autoreleasepool {
                ScreenshotService.clipboardImage(from: .general)
                    .flatMap { ScreenshotService.imageCapture(from: $0) }
            }
        }) { [weak self] capture in
            guard let self, self.window != nil else { return }
            guard let capture, self.model.pasteImage(capture.image) else {
                NSSound.beep()
                return
            }
        }
    }

    /// Copy, Paste, Duplicate and Delete for the mark under the pointer.
    /// Returns false, leaving the click alone, off the canvas, while text is
    /// being typed, or in a tool that does not place marks.
    private func showMarkMenu(for event: NSEvent, in window: NSWindow) -> Bool {
        guard let point = model.hoverImagePoint, let view = window.contentView,
              model.editingTextID == nil, model.tool != .crop, model.tool != .expandCanvas
        else { return false }
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, key: String, enabled: Bool = true, action: @escaping () -> Void) {
            let item = NSMenuItem(title: title, action: #selector(MarkMenuAction.run), keyEquivalent: key)
            let target = MarkMenuAction(action)
            item.target = target
            item.representedObject = target
            item.isEnabled = enabled
            menu.addItem(item)
        }
        if model.tool == .marquee, model.pixelSelection?.contains(point) == true {
            addPixelSelectionItems(to: menu, add)
            NSMenu.popUpContextMenu(menu, with: event, for: view)
            return true
        }
        model.selectForContextMenu(at: point)
        let hasMark = !model.selectedIDs.isEmpty
        add(strings.markCopy, key: "", enabled: hasMark) { [weak self] in
            self?.model.copySelectedMark()
        }
        add(strings.markPaste, key: "v", enabled: model.hasCopiedMark || Self.clipboardMayHoldImage()) {
            [weak self] in
            guard let self else { return }
            if !self.model.pasteCopiedMark(at: point), !self.model.pasteCopiedPixels() {
                self.pasteImageFromClipboard()
            }
        }
        add(strings.markDuplicate, key: "d", enabled: hasMark) { [weak self] in
            self?.model.duplicateSelected()
        }
        menu.addItem(.separator())
        add(strings.markDelete, key: "\u{8}", enabled: hasMark) { [weak self] in
            self?.model.deleteSelected()
        }
        if let delete = menu.items.last { delete.keyEquivalentModifierMask = [] }
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        return true
    }

    /// The right-click menu inside a pixel selection: the selection's own
    /// Edit commands, as Preview offers them.
    private func addPixelSelectionItems(to menu: NSMenu,
                                        _ add: (String, String, Bool, @escaping () -> Void) -> Void) {
        add(strings.markCut, "x", true) { [weak self] in self?.cutPixelSelection() }
        add(strings.markCopy, "c", true) { [weak self] in self?.copyPixelSelection() }
        add(strings.markPaste, "v", model.hasCopiedMark || model.hasCopiedPixels || Self.clipboardMayHoldImage()) {
            [weak self] in self?.paste()
        }
        add(strings.markDuplicate, "d", true) { [weak self] in self?.model.liftPixelSelection(cutting: false) }
        menu.addItem(.separator())
        add(strings.cropToSelection, "k", true) { [weak self] in self?.model.cropToPixelSelection() }
        add(strings.invertSelection, "I", true) { [weak self] in self?.model.invertPixelSelection() }
        menu.addItem(.separator())
        add(strings.markDelete, "\u{8}", true) { [weak self] in self?.model.erasePixelSelection() }
        if let delete = menu.items.last { delete.keyEquivalentModifierMask = [] }
    }

    /// Copies the selected pixels as a picture, transparent outside the
    /// selection, and keeps the editor open for more.
    @discardableResult
    private func copyPixelSelection() -> Bool {
        guard let pixels = model.selectedPixels(),
              Self.copyClipboardPayload(ClipboardPayload(
                png: ScreenshotRenderer.pngData(from: pixels.image, scale: model.scale),
                tiff: ScreenshotRenderer.tiffData(from: pixels.image, scale: model.scale)))
        else {
            NSSound.beep()
            return false
        }
        model.rememberCopiedPixels(pixels.image, rect: pixels.rect,
                                   changeCount: NSPasteboard.general.changeCount)
        return true
    }

    /// Copies the selected pixels, then clears them: one undo step.
    private func cutPixelSelection() {
        if copyPixelSelection() { model.erasePixelSelection() }
    }

    /// Copied marks first, then pixels copied from a selection, then
    /// whatever picture the clipboard holds.
    private func paste() {
        if !model.pasteCopiedMark(), !model.pasteCopiedPixels() { pasteImageFromClipboard() }
    }

    /// A quick look at the clipboard's types, without reading the image.
    private static func clipboardMayHoldImage() -> Bool {
        let types = NSPasteboard.general.types ?? []
        return types.contains(.fileURL) || types.contains(.png) || types.contains(.tiff)
            || NSImage.imageTypes.contains { types.contains(NSPasteboard.PasteboardType($0)) }
    }

    private final class MarkMenuAction: NSObject {
        private let action: () -> Void
        init(_ action: @escaping () -> Void) { self.action = action }
        @objc func run() { action() }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = Int(event.keyCode)
        if ScreenshotSupport.editorIgnoresRepeatedOutputKey(
            keyCode: key, command: flags.contains(.command), isRepeat: event.isARepeat) {
            return true
        }

        // The arrows nudge a selected mark before anything reads them as a
        // tool key; with nothing selected they keep their usual job.
        if flags.isDisjoint(with: [.command, .control, .option]),
           let step = ScreenshotSupport.nudgeStep(keyCode: key, shift: flags.contains(.shift)) {
            return model.nudgeSelected(by: step)
        }

        let orderRaw = UserDefaults.standard.string(forKey: DefaultsKey.screenshotToolOrder)
        let bindingsRaw = UserDefaults.standard.string(forKey: DefaultsKey.screenshotToolShortcuts)
        let enabled = UserDefaults.standard.bool(forKey: DefaultsKey.screenshotToolShortcutsEnabled)
        let hiddenRaw = UserDefaults.standard.string(forKey: DefaultsKey.screenshotHiddenTools)
        let number = event.characters?.first.flatMap { Int(String($0)) }
        if let tool = ScreenshotSupport.Tool.shortcutTool(
            keyCode: Int64(key), modifiers: GlobalShortcutModifiers(eventFlags: flags),
            number: number, orderRaw: orderRaw, bindingsRaw: bindingsRaw, enabled: enabled,
            capsLockOn: flags.contains(.capsLock), hiddenRaw: hiddenRaw) {
            model.tool = tool
            return true
        }

        if flags.contains(.command) {
            switch key {
            case kVK_ANSI_C:
                // A pixel selection copies its pixels and text selected on
                // the canvas copies as text, both keeping the editor open;
                // otherwise the capture leaves as an image.
                if model.pixelSelection != nil {
                    copyPixelSelection()
                } else if !model.selectedWordIndexes.isEmpty {
                    copySelectedText()
                } else if !ScreenshotSupport.editorIgnoresPostedCopy(
                    sourceProcessID: event.cgEvent?.getIntegerValueField(.eventSourceUnixProcessID) ?? 0,
                    ownProcessID: Int64(getpid()),
                    now: ProcessInfo.processInfo.systemUptime,
                    lastPointerActivity: model.lastPointerActivityUptime) {
                    copyToClipboard()
                }
                return true
            case kVK_ANSI_X:
                guard flags.isDisjoint(with: [.shift, .option, .control]) else { return false }
                if model.pixelSelection != nil {
                    cutPixelSelection()
                } else if !model.selectedIDs.isEmpty {
                    model.copySelectedMark()
                    model.deleteSelected()
                } else {
                    return false
                }
                return true
            case kVK_ANSI_V:
                paste()
                return true
            case kVK_ANSI_D:
                if !model.liftPixelSelection(cutting: false) { model.duplicateSelected() }
                return true
            case kVK_ANSI_A:
                // With the selection tool ⌘A selects every pixel; elsewhere
                // it picks every mark.
                if model.tool == .marquee { model.selectAllPixels() } else { model.selectAll() }
                return true
            case kVK_ANSI_K:
                guard flags.isDisjoint(with: [.shift, .option, .control]), model.pixelSelection != nil
                else { return false }
                if !model.cropToPixelSelection() { NSSound.beep() }
                return true
            case kVK_ANSI_I:
                guard flags.contains(.shift), flags.isDisjoint(with: [.option, .control]),
                      model.tool == .marquee else { return false }
                model.invertPixelSelection()
                return true
            case kVK_ANSI_S:
                if flags.contains(.shift) { saveAs() } else { save() }
                return true
            case kVK_ANSI_Z:
                if flags.contains(.shift) { model.redo() } else { model.undo() }
                return true
            case kVK_ANSI_P: pin(); return true
            case kVK_Delete, kVK_ForwardDelete:
                discardAndClose()
                return true
            case kVK_ANSI_0: model.zoomOverride = nil; return true
            case kVK_ANSI_1: model.zoomOverride = 1 / model.scale; return true
            case kVK_ANSI_Equal: model.adjustZoom(by: 1.25); return true
            case kVK_ANSI_Minus: model.adjustZoom(by: 0.8); return true
            default:
                return false
            }
        }
        guard flags.isDisjoint(with: [.command, .control, .option]) else { return false }

        switch key {
        case kVK_Delete, kVK_ForwardDelete:
            if !model.erasePixelSelection() { model.deleteSelected() }
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if model.tool == .crop, model.cropDraft != nil {
                model.applyCrop()
            } else {
                copyToClipboard()
            }
            return true
        case kVK_Escape:
            if model.tool == .expandCanvas {
                model.leaveCanvasExpansion()
            } else if model.tool == .crop, model.cropDraft != nil {
                model.tool = .select
            } else if model.pixelSelection != nil {
                model.clearPixelSelection()
            } else if !model.selectedWordIndexes.isEmpty {
                model.clearTextSelection()
            } else if model.selectedID != nil {
                model.selectedID = nil
            } else {
                window?.performClose(nil)
            }
            return true
        default:
            return false
        }
    }

    // MARK: Export actions

    /// Uploads the rendered editor result without copying the URL or closing
    /// the editor. The view presents the owner controls after it succeeds.
    func share(duration: ScreenshotShareDuration,
               completion: @escaping (ScreenshotShareRecord?) -> Void) {
        guard let export = model.exportImage() else {
            QuickToolHUD.show(icon: "link", message: strings.shareFailedHUD)
            completion(nil)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else {
                completion(nil)
                return
            }
            let data = await Task.detached(priority: .userInitiated) {
                ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
            }.value
            guard let data else {
                QuickToolHUD.show(icon: "link", message: self.strings.shareFailedHUD)
                completion(nil)
                return
            }
            // Rendering may outlive the editor or the feature. Recheck before
            // transmitting the capture, not only when the server answers.
            guard self.window != nil,
                  AppFeature.screenshot.isAvailable,
                  UserDefaults.standard.bool(forKey: DefaultsKey.screenshotSharingEnabled) else {
                completion(nil)
                return
            }
            do {
                let record = try await ScreenshotShareService.shared.createLink(
                    pngData: data, duration: duration)
                guard self.window != nil,
                      AppFeature.screenshot.isAvailable,
                      UserDefaults.standard.bool(forKey: DefaultsKey.screenshotSharingEnabled) else {
                    try? await ScreenshotShareService.shared.delete(record)
                    completion(nil)
                    return
                }
                self.model.markExported()
                completion(record)
            } catch {
                QuickToolHUD.show(icon: "link", message: self.strings.shareFailedHUD)
                NSSound.beep()
                completion(nil)
            }
        }
    }

    /// The edited image as it would be saved, in a temporary file for the
    /// system share sheet.
    func shareFile() -> URL? {
        guard let export = model.exportImage() else { return nil }
        return ScreenshotService.temporaryExportFile(image: export.image, scale: export.scale,
                                                     strings: strings, preferredFormat: sourceFormat)
    }

    /// Every final output closes the editor: the capture leaves the app
    /// and the window's job is done, so nothing lingers to tidy up.
    func copyToClipboard() {
        guard let export = model.exportImage() else { return }
        guard Self.copyImage(export, fileNamePrefix: strings.fileNamePrefix) else {
            NSSound.beep()
            return
        }
        model.markExported()
        QuickToolHUD.show(icon: "camera.viewfinder", message: strings.copiedHUD)
        window?.close()
    }

    @discardableResult
    static func copyImage(_ export: ScreenshotRenderer.Export, fileNamePrefix: String,
                          savedFile: URL? = nil) -> Bool {
        guard let data = ScreenshotRenderer.pngData(from: export.image, scale: export.scale)
        else { return false }
        let payload = clipboardPayload(from: export, png: data)
        if UserDefaults.standard.bool(forKey: DefaultsKey.screenshotCopyImageOnly) {
            return copyClipboardPayload(payload)
        }
        // A preview can reuse the original saved file. If it moved or was
        // replaced, all pasteboard representations must still match the capture.
        if let savedFile,
           (try? savedFile.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
           (try? Data(contentsOf: savedFile, options: .mappedIfSafe)) == data {
            return copyFile(savedFile, payload: payload, imageOnly: false)
        }
        // The cache refuses a folder behind a link, such as Caches moved to
        // another drive. The image can still be copied without its file.
        let name = ScreenshotSupport.fileName(prefix: fileNamePrefix, date: Date())
        guard let folder = ScreenshotSupport.copiedFilesDirectory(),
              let url = try? ScreenshotSupport.copiedFile(data: data, name: name,
                                                          directory: folder) else {
            return copyClipboardPayload(payload)
        }
        guard copyFile(url, payload: payload, imageOnly: false) else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        ScreenshotSupport.pruneCopiedFiles(in: folder, preserving: url)
        return true
    }

    @discardableResult
    static func copyFile(_ url: URL?, payload: ClipboardPayload,
                         imageOnly: Bool = UserDefaults.standard.bool(
                            forKey: DefaultsKey.screenshotCopyImageOnly)) -> Bool {
        // Chromium treats a file URL as a file even when the same item has
        // PNG/TIFF data. Keep the file representation for apps that need it,
        // and let image-only copies reach image paste targets instead.
        if imageOnly { return copyClipboardPayload(payload) }
        guard let url else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        guard item.setString(url.absoluteString, forType: .fileURL) else { return false }
        if let png = payload.png {
            item.setData(png, forType: .png)
        }
        if let tiff = payload.tiff {
            item.setData(tiff, forType: .tiff)
        }
        guard pasteboard.writeObjects([item]) else { return false }
        pasteboard.declareVorssaintSource()
        return true
    }

    struct ClipboardPayload: Sendable {
        let png: Data?
        let tiff: Data?
    }

    static func clipboardPayload(from export: ScreenshotRenderer.Export) -> ClipboardPayload {
        clipboardPayload(from: export,
                         png: ScreenshotRenderer.pngData(from: export.image, scale: export.scale))
    }

    static func clipboardPayload(from export: ScreenshotRenderer.Export,
                                 png: Data?) -> ClipboardPayload {
        ClipboardPayload(png: png,
                         tiff: ScreenshotRenderer.tiffData(from: export.image, scale: export.scale))
    }

    @discardableResult
    static func copyClipboardPayload(_ payload: ClipboardPayload) -> Bool {
        guard payload.png != nil || payload.tiff != nil else { return false }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        if let png = payload.png {
            item.setData(png, forType: .png)
        }
        if let tiff = payload.tiff {
            item.setData(tiff, forType: .tiff)
        }
        guard pasteboard.writeObjects([item]) else { return false }
        pasteboard.declareVorssaintSource()
        return true
    }

    func save() {
        guard let export = model.exportImage(),
              let file = ScreenshotImageFile.encode(export, preferredFormat: sourceFormat)
        else { return }
        let (url, consumedNumber) = ScreenshotService.saveDestination(
            strings: strings, fileExtension: file.format.fileExtension)
        do {
            try file.data.write(to: url, options: .atomic)
            ScreenshotSupport.markAsScreenCapture(url)
            model.markExported()
            // Saved like every capture, so copied like one too: the file, the
            // way Finder copies it, with the picture beside it.
            let copied = ScreenshotSupport.capturesCopyToClipboard()
                && Self.copyFile(url, payload: Self.clipboardPayload(from: export))
            QuickToolHUD.show(icon: "camera.viewfinder",
                              message: String(format: copied ? strings.savedAndCopiedHUDFormat
                                                             : strings.savedHUDFormat,
                                              url.deletingLastPathComponent().lastPathComponent))
            window?.close()
        } catch {
            if let consumedNumber {
                ScreenshotService.rewindNumberSequence(toReuse: consumedNumber)
            }
            NSSound.beep()
        }
    }

    func saveAs() {
        guard let window, let export = model.exportImage(),
              let file = ScreenshotImageFile.encode(export, preferredFormat: sourceFormat) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [file.format.contentType]
        panel.nameFieldStringValue = ScreenshotSupport.fileName(
            prefix: strings.fileNamePrefix, date: Date(), fileExtension: file.format.fileExtension)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try file.data.write(to: url, options: .atomic)
                self.model.markExported()
                self.window?.close()
            } catch {
                NSSound.beep()
            }
        }
    }

    /// The edited image goes to the shelf as a file named like a saved
    /// capture, and the editor closes as it does after Save.
    func addToShelf() {
        guard let export = model.exportImage(),
              let file = ScreenshotImageFile.encode(export, preferredFormat: sourceFormat)
        else { return }
        let name = ScreenshotSupport.fileName(prefix: strings.fileNamePrefix, date: Date(),
                                             fileExtension: file.format.fileExtension)
        guard ShelfService.shared.shelveGeneratedFile(file.data, named: name) != nil else {
            NSSound.beep()
            return
        }
        model.markExported()
        QuickToolHUD.show(icon: "tray.full", message: L10n.shared.s.shelfName)
        window?.close()
    }

    /// Pinning snapshots the current export and leaves the editor open.
    func pin() {
        guard let export = model.exportImage(withBackdrop: false) else { return }
        ScreenshotPinController.shared.pin(image: export.image, scale: export.scale)
        model.markExported()
    }

    /// Copies the words selected on the canvas as plain text.
    func copySelectedText() {
        let text = model.selectedText
        guard !text.isEmpty else { return }
        ScreenTextService.copyRecognizedText(text)
    }

    /// Shows the detected code's content in the shared result panel; the
    /// editor stays open behind it so the capture can still be worked on.
    func showQRResult() {
        guard let reading = model.qrReading else { return }
        QRResultController.shared.show(reading: reading)
    }

    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.isDirty || model.hasPendingTextChanges else { return true }
        let alert = NSAlert()
        alert.messageText = strings.discardTitle
        alert.informativeText = strings.discardMessage
        alert.addButton(withTitle: strings.discardConfirm)
        alert.addButton(withTitle: strings.cancel)
        alert.alertStyle = .warning
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// A Command-Tab away never delivers the key's release here.
    func windowDidResignKey(_ notification: Notification) {
        model.commandKeyChanged(false)
    }

    func windowWillClose(_ notification: Notification) {
        if let pointerMonitor {
            NSEvent.removeMonitor(pointerMonitor)
            self.pointerMonitor = nil
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let contextMenuMonitor {
            NSEvent.removeMonitor(contextMenuMonitor)
            self.contextMenuMonitor = nil
        }
        if let modifierMonitor {
            NSEvent.removeMonitor(modifierMonitor)
            self.modifierMonitor = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        window?.delegate = nil
        window = nil
        ScreenshotService.shared.editorDidClose(self)
    }
}
