// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Vorssaint

import AppKit
import SwiftUI

/// Lucide's "scroll" icon (lucide.dev, lucide-static 1.92.0, ISC license),
/// the scrolling capture's symbol wherever that tool shows one. SF Symbols has
/// no scroll, so it travels as the name `ScreenCaptureTool.scrolling` gives,
/// and `Image(symbol:pointSize:weight:)` draws it as a template image the
/// size and weight an SF Symbol would have there.
enum LucideScrollSymbol {
    static let name = CaptureSymbolName.lucideScroll

    /// The icon's two strokes in its 24 by 24 view box, from
    ///   M19 17V5a2 2 0 0 0-2-2H4
    ///   M8 21h12a2 2 0 0 0 2-2v-1a1 1 0 0 0-1-1H11a1 1 0 0 0-1 1v1
    ///     a2 2 0 1 1-4 0V5a2 2 0 1 0-4 0v2a1 1 0 0 0 1 1h3
    static let path: CGPath = {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 19, y: 17))
        path.addArc(tangent1End: CGPoint(x: 19, y: 3), tangent2End: CGPoint(x: 4, y: 3), radius: 2)
        path.addLine(to: CGPoint(x: 4, y: 3))

        path.move(to: CGPoint(x: 8, y: 21))
        path.addArc(tangent1End: CGPoint(x: 22, y: 21), tangent2End: CGPoint(x: 22, y: 17), radius: 2)
        path.addArc(tangent1End: CGPoint(x: 22, y: 17), tangent2End: CGPoint(x: 11, y: 17), radius: 1)
        path.addArc(tangent1End: CGPoint(x: 10, y: 17), tangent2End: CGPoint(x: 10, y: 19), radius: 1)
        path.addLine(to: CGPoint(x: 10, y: 19))
        // The curl under the sheet, then the roll at its top, y pointing down.
        path.addArc(center: CGPoint(x: 8, y: 19), radius: 2, startAngle: 0, endAngle: .pi, clockwise: false)
        path.addLine(to: CGPoint(x: 6, y: 5))
        path.addArc(center: CGPoint(x: 4, y: 5), radius: 2, startAngle: 0, endAngle: -.pi, clockwise: true)
        path.addArc(tangent1End: CGPoint(x: 2, y: 8), tangent2End: CGPoint(x: 6, y: 8), radius: 1)
        path.addLine(to: CGPoint(x: 6, y: 8))
        return path
    }()

    /// How wide an SF Symbol's stroke is, as a share of its point size.
    private static func strokeShare(_ weight: NSFont.Weight) -> CGFloat {
        switch weight {
        case ...NSFont.Weight.ultraLight: return 0.03
        case ...NSFont.Weight.thin: return 0.045
        case ...NSFont.Weight.light: return 0.065
        case ...NSFont.Weight.regular: return 0.083
        case ...NSFont.Weight.medium: return 0.093
        case ...NSFont.Weight.semibold: return 0.104
        case ...NSFont.Weight.bold: return 0.118
        case ...NSFont.Weight.heavy: return 0.135
        default: return 0.15
        }
    }

    private static var images: [String: NSImage] = [:]

    /// A template image, so it takes the color of the text around it: a
    /// square about as big as an SF Symbol of `pointSize`, its stroke as
    /// heavy as that symbol's at `weight`.
    static func image(pointSize: CGFloat, weight: NSFont.Weight = .regular) -> NSImage {
        let key = "\(pointSize) \(weight.rawValue)"
        if let image = images[key] { return image }
        let side = (pointSize * 1.14).rounded()
        let scale = side / 24
        let lineWidth = pointSize * strokeShare(weight)
        let image = NSImage(size: NSSize(width: side, height: side), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: scale, y: scale)
            context.addPath(path)
            context.setLineWidth(lineWidth / scale)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setStrokeColor(NSColor.black.cgColor)
            context.strokePath()
            return true
        }
        image.isTemplate = true
        images[key] = image
        return image
    }
}

extension Image {
    /// An SF Symbol, or Lucide's scroll when `name` is its name, at the size
    /// and weight the symbol is drawn with there. Other symbols still take
    /// their size from the surrounding font.
    init(symbol name: String, pointSize: CGFloat, weight: NSFont.Weight = .regular) {
        if name == LucideScrollSymbol.name {
            self = Image(nsImage: LucideScrollSymbol.image(pointSize: pointSize, weight: weight))
                .renderingMode(.template)
        } else {
            self.init(systemName: name)
        }
    }
}
