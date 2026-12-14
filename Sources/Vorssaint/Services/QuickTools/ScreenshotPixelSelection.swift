// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import CoreGraphics

/// The pixels a Preview-style rectangular selection holds: rectangles added
/// or taken away in the order they were drawn, optionally inverted, never
/// past the capture's edge. Geometry is in image pixels with the origin at
/// the top left, on whole pixels, so a copy or a clear never splits one.
struct ScreenshotPixelSelection: Equatable {
    struct Step: Equatable {
        var rect: CGRect
        var subtracts: Bool
    }

    /// One straight piece of the selection's edge, for the marching ants.
    struct Segment: Equatable {
        var start: CGPoint
        var end: CGPoint
    }

    let steps: [Step]
    let inverted: Bool
    let bounds: CGRect
    /// Disjoint rectangles that together are exactly the selected pixels.
    let cells: [CGRect]
    /// The edge between selected and unselected pixels, the capture's own
    /// edge included where the selection reaches it.
    let outline: [Segment]

    /// A selection of `rect`, or nil when nothing of it lies on the capture.
    init?(rect: CGRect, in size: CGSize) {
        self.init(steps: [Step(rect: rect, subtracts: false)], inverted: false,
                  bounds: CGRect(origin: .zero, size: size))
    }

    /// Every pixel of a capture of this size, as ⌘A selects it.
    static func all(in size: CGSize) -> ScreenshotPixelSelection? {
        ScreenshotPixelSelection(rect: CGRect(origin: .zero, size: size), in: size)
    }

    private init?(steps: [Step], inverted: Bool, bounds: CGRect) {
        let snappedSteps = steps.compactMap { step -> Step? in
            let rect = Self.snapped(step.rect, within: bounds)
            return rect.isEmpty ? nil : Step(rect: rect, subtracts: step.subtracts)
        }
        let grid = Self.grid(snappedSteps, inverted: inverted, bounds: bounds)
        guard !grid.cells.isEmpty else { return nil }
        self.steps = snappedSteps
        self.inverted = inverted
        self.bounds = bounds
        cells = grid.cells
        outline = grid.outline
    }

    /// `base` with `rect` added, as Shift does, or taken away, as Option
    /// does; without a base, a fresh selection of `rect`. Nil once nothing
    /// is left selected.
    static func combining(_ base: ScreenshotPixelSelection?, with rect: CGRect,
                          subtracting: Bool, in size: CGSize) -> ScreenshotPixelSelection? {
        guard let base, base.bounds.size == size else {
            return subtracting ? nil : ScreenshotPixelSelection(rect: rect, in: size)
        }
        return ScreenshotPixelSelection(steps: base.steps + [Step(rect: rect, subtracts: subtracting)],
                                        inverted: base.inverted, bounds: base.bounds)
    }

    /// Every pixel this leaves out, and none it holds; nil when it holds
    /// the whole capture.
    func inverting() -> ScreenshotPixelSelection? {
        ScreenshotPixelSelection(steps: steps, inverted: !inverted, bounds: bounds)
    }

    /// The smallest rectangle holding every selected pixel.
    var boundingBox: CGRect {
        cells.dropFirst().reduce(cells[0]) { $0.union($1) }
    }

    /// True when the selected pixels fill their bounding box.
    var isRectangle: Bool {
        let box = boundingBox
        return cells.reduce(0) { $0 + $1.width * $1.height } == box.width * box.height
    }

    func contains(_ point: CGPoint) -> Bool {
        cells.contains { $0.contains(point) }
    }

    /// True when every pixel of `rect` is selected.
    func covers(_ rect: CGRect) -> Bool {
        let rect = rect.standardized
        guard rect.width > 0, rect.height > 0 else { return contains(rect.origin) }
        let covered = cells.reduce(CGFloat(0)) { total, cell in
            let overlap = cell.intersection(rect)
            return overlap.isNull ? total : total + overlap.width * overlap.height
        }
        return covered >= rect.width * rect.height - 0.5
    }

    /// Whole pixels inside `bounds`; a rectangle drawn past the edge keeps
    /// only its part on the capture.
    static func snapped(_ rect: CGRect, within bounds: CGRect) -> CGRect {
        let rect = rect.standardized
        guard rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite
        else { return .null }
        let minX = max(bounds.minX, rect.minX.rounded()), minY = max(bounds.minY, rect.minY.rounded())
        let maxX = min(bounds.maxX, rect.maxX.rounded()), maxY = min(bounds.maxY, rect.maxY.rounded())
        guard maxX > minX, maxY > minY else { return .null }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    /// Splits the capture on every rectangle's edges and decides each
    /// piece once: the last rectangle that covers it says whether it is in,
    /// then inversion flips it. Selected pieces merge into runs along each
    /// row, and the edge is every side a selected piece shares with an
    /// unselected one or the capture's border.
    private static func grid(_ steps: [Step], inverted: Bool,
                             bounds: CGRect) -> (cells: [CGRect], outline: [Segment]) {
        let xs = Array(Set([bounds.minX, bounds.maxX] + steps.flatMap { [$0.rect.minX, $0.rect.maxX] })).sorted()
        let ys = Array(Set([bounds.minY, bounds.maxY] + steps.flatMap { [$0.rect.minY, $0.rect.maxY] })).sorted()
        guard xs.count >= 2, ys.count >= 2 else { return ([], []) }
        let columns = xs.count - 1, rows = ys.count - 1
        var inside = [[Bool]](repeating: [Bool](repeating: false, count: columns), count: rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let center = CGPoint(x: (xs[column] + xs[column + 1]) / 2, y: (ys[row] + ys[row + 1]) / 2)
                var selected = false
                for step in steps where step.rect.contains(center) { selected = !step.subtracts }
                inside[row][column] = selected != inverted
            }
        }
        func selected(_ row: Int, _ column: Int) -> Bool {
            rows > row && row >= 0 && columns > column && column >= 0 && inside[row][column]
        }
        var cells: [CGRect] = []
        var horizontal: [CGFloat: [ClosedRange<CGFloat>]] = [:]
        var vertical: [CGFloat: [ClosedRange<CGFloat>]] = [:]
        for row in 0..<rows {
            var runStart: Int?
            for column in 0...columns {
                if selected(row, column) {
                    if runStart == nil { runStart = column }
                    if !selected(row - 1, column) { horizontal[ys[row], default: []].append(xs[column]...xs[column + 1]) }
                    if !selected(row + 1, column) { horizontal[ys[row + 1], default: []].append(xs[column]...xs[column + 1]) }
                    if !selected(row, column - 1) { vertical[xs[column], default: []].append(ys[row]...ys[row + 1]) }
                    if !selected(row, column + 1) { vertical[xs[column + 1], default: []].append(ys[row]...ys[row + 1]) }
                } else if let start = runStart {
                    cells.append(CGRect(x: xs[start], y: ys[row], width: xs[column] - xs[start],
                                        height: ys[row + 1] - ys[row]))
                    runStart = nil
                }
            }
        }
        var outline: [Segment] = []
        for (y, spans) in horizontal.sorted(by: { $0.key < $1.key }) {
            for span in merged(spans) {
                outline.append(Segment(start: CGPoint(x: span.lowerBound, y: y), end: CGPoint(x: span.upperBound, y: y)))
            }
        }
        for (x, spans) in vertical.sorted(by: { $0.key < $1.key }) {
            for span in merged(spans) {
                outline.append(Segment(start: CGPoint(x: x, y: span.lowerBound), end: CGPoint(x: x, y: span.upperBound)))
            }
        }
        return (cells, outline)
    }

    /// Joins spans that touch end to end into one, so the ants run along a
    /// straight edge without restarting their dash at every piece.
    private static func merged(_ spans: [ClosedRange<CGFloat>]) -> [ClosedRange<CGFloat>] {
        var result: [ClosedRange<CGFloat>] = []
        for span in spans.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = result.last, last.upperBound >= span.lowerBound {
                result[result.count - 1] = last.lowerBound...max(last.upperBound, span.upperBound)
            } else {
                result.append(span)
            }
        }
        return result
    }

    // MARK: - Pixels

    private static func context(width: Int, height: Int) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }

    /// The selected pixels of `image`, cut to the selection's bounding box
    /// and transparent wherever the selection does not reach.
    func copy(of image: CGImage) -> CGImage? {
        let box = boundingBox
        guard CGFloat(image.width) == bounds.width, CGFloat(image.height) == bounds.height,
              let context = Self.context(width: Int(box.width), height: Int(box.height))
        else { return nil }
        // Core Graphics counts rows from the bottom; the selection from the top.
        context.clip(to: cells.map {
            CGRect(x: $0.minX - box.minX, y: box.maxY - $0.maxY, width: $0.width, height: $0.height)
        })
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: -box.minX, y: box.maxY - bounds.height,
                                       width: bounds.width, height: bounds.height))
        return context.makeImage()
    }

    /// `image` with every selected pixel made transparent.
    func clearing(_ image: CGImage) -> CGImage? {
        guard CGFloat(image.width) == bounds.width, CGFloat(image.height) == bounds.height,
              let context = Self.context(width: image.width, height: image.height)
        else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.draw(image, in: bounds)
        for cell in cells {
            context.clear(CGRect(x: cell.minX, y: bounds.height - cell.maxY, width: cell.width, height: cell.height))
        }
        return context.makeImage()
    }
}
