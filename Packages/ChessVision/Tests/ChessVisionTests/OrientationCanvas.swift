import CoreGraphics
import CoreText
import Foundation
@testable @_spi(Testing) import ChessVision

/// A drawing surface for orientation and clock tests: a flat board, text labels and simple shapes
/// drawn with Core Graphics into an RGBA buffer, so the tests need no data files.
struct OrientationCanvas {
    let width: Int
    let height: Int
    private let context: CGContext

    init(width: Int, height: Int, background: RGB = SyntheticBoard.background) {
        self.width = width
        self.height = height
        context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Top-left origin, as in image pixel coordinates.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        fill(CGRect(x: 0, y: 0, width: width, height: height), background)
    }

    static func color(_ c: RGB) -> CGColor {
        CGColor(srgbRed: c.r / 255, green: c.g / 255, blue: c.b / 255, alpha: 1)
    }

    func fill(_ rect: CGRect, _ color: RGB, cornerRadius: CGFloat = 0) {
        context.setFillColor(Self.color(color))
        context.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        context.fillPath()
    }

    /// A flat green board with its top-left corner at `origin`.
    func board(origin: CGPoint, cell: CGFloat) {
        for row in 0..<8 {
            for column in 0..<8 {
                let color = (row + column) % 2 == 0 ? SyntheticBoard.greenLight : SyntheticBoard.greenDark
                fill(CGRect(x: origin.x + CGFloat(column) * cell, y: origin.y + CGFloat(row) * cell, width: cell, height: cell), color)
            }
        }
    }

    /// Draws `text` with its bounding box's top-left corner at `point` (image coordinates).
    func text(_ text: String, at point: CGPoint, size: CGFloat, color: RGB, bold: Bool = false) {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): Self.color(color),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        context.saveGState()
        // Text is drawn in a flipped-back coordinate system around the baseline.
        context.translateBy(x: point.x - bounds.minX, y: point.y + bounds.maxY)
        context.scaleBy(x: 1, y: -1)
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// Size of `text` as drawn by `text(_:at:size:color:)`.
    static func textSize(_ text: String, size: CGFloat, bold: Bool = false) -> CGSize {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        return CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).size
    }

    /// A clock icon: a ring with two hands.
    func clockIcon(center: CGPoint, radius: CGFloat, color: RGB) {
        context.setStrokeColor(Self.color(color))
        context.setLineWidth(radius * 0.22)
        context.strokeEllipse(in: CGRect(x: center.x - radius * 0.89, y: center.y - radius * 0.89,
                                         width: radius * 1.78, height: radius * 1.78))
        context.setLineCap(.round)
        context.move(to: CGPoint(x: center.x, y: center.y - radius * 0.5))
        context.addLine(to: center)
        context.addLine(to: CGPoint(x: center.x + radius * 0.4, y: center.y + radius * 0.35))
        context.strokePath()
    }

    /// The pause icon of a daily game on vacation: two bars.
    func pauseIcon(center: CGPoint, radius: CGFloat, color: RGB) {
        fill(CGRect(x: center.x - radius * 0.7, y: center.y - radius, width: radius * 0.5, height: radius * 2), color)
        fill(CGRect(x: center.x + radius * 0.2, y: center.y - radius, width: radius * 0.5, height: radius * 2), color)
    }

    var image: RGBAImage {
        let bytes = context.data!.bindMemory(to: UInt8.self, capacity: width * height * 4)
        return RGBAImage(width: width, height: height, data: Array(UnsafeBufferPointer(start: bytes, count: width * height * 4)))
    }
}

extension BoardDetection {
    /// The detection of a flat green board drawn by `OrientationCanvas.board`.
    static func flatGreen(origin: CGPoint, cell: CGFloat) -> BoardDetection {
        let colors = (0..<64).map { ($0 / 8 + $0 % 8) % 2 == 0 ? SyntheticBoard.greenLight : SyntheticBoard.greenDark }
        return BoardDetection(originX: Double(origin.x), originY: Double(origin.y), cellSize: Double(cell), score: 0.9,
                              lightColor: SyntheticBoard.greenLight, darkColor: SyntheticBoard.greenDark, cellColors: colors)
    }
}
