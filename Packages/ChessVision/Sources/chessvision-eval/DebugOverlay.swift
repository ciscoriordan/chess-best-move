import ChessCore
import CoreGraphics
import CoreText
import Foundation
@_spi(Testing) import ChessVision

/// Draws a debug overlay: the board region of the screenshot with the detected rectangle (red),
/// the labeled rectangle (green), tinted cells (cyan), and per-cell predictions with confidence
/// (red text where the prediction disagrees with the label; "*" marks a cell relabeled by the
/// consistency repair).
enum DebugOverlay {
    static func render(source: CGImage, label: LabeledImage, analysis: BoardRecognizer.Analysis?, caption: [String]) -> CGImage? {
        let rect = analysis?.result.boardRect ?? label.boardRect
        let margin = rect.width * 0.08
        let region = rect.insetBy(dx: -margin, dy: -margin)
            .intersection(CGRect(x: 0, y: 0, width: source.width, height: source.height))
        let scale = min(1.0, 900 / region.width)
        let captionHeight = CGFloat(18 * caption.count + 12)
        let width = Int(region.width * scale), height = Int(region.height * scale + captionHeight)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cropped = source.cropping(to: region.integral) else { return nil }
        context.setFillColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // CoreGraphics has a bottom-left origin; map image coordinates (top-left) explicitly.
        let imageHeight = region.height * scale
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: region.width * scale, height: imageHeight))
        func toContext(_ r: CGRect) -> CGRect {
            CGRect(x: (r.minX - region.minX) * scale, y: imageHeight - (r.maxY - region.minY) * scale,
                   width: r.width * scale, height: r.height * scale)
        }
        context.setLineWidth(2)
        context.setStrokeColor(CGColor(red: 0, green: 0.9, blue: 0, alpha: 1))
        context.stroke(toContext(label.boardRect))

        guard let analysis else {
            drawCaption(context, caption, height: captionHeight, top: CGFloat(height))
            return context.makeImage()
        }
        let result = analysis.result
        context.setStrokeColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.stroke(toContext(result.boardRect))
        let cell = analysis.detection.cellSize
        let truthCells = DisplayGrid.toCells(label.board, whiteAtBottom: label.whiteAtBottom)
        let unknownCells = Set(label.unknownSquares.compactMap { Square(index: $0) }
            .map { DisplayGrid.cell(of: $0, whiteAtBottom: label.whiteAtBottom) })
        for index in 0..<64 {
            let row = index / 8, column = index % 8
            let cellRect = CGRect(x: analysis.detection.originX + Double(column) * cell,
                                  y: analysis.detection.originY + Double(row) * cell, width: cell, height: cell)
            let target = toContext(cellRect)
            if analysis.tintedCells.contains(index) {
                context.setStrokeColor(CGColor(red: 0, green: 0.9, blue: 1, alpha: 1))
                context.setLineWidth(3)
                context.stroke(target.insetBy(dx: 3, dy: 3))
            }
            let piece = analysis.displayPieces[index]
            let repaired = analysis.repairs.contains { $0.cell == index } ? "*" : ""
            let text = String(format: "%@%@ %.2f", piece.map { String($0.fenCharacter) } ?? "·", repaired, analysis.displayConfidences[index])
            // Unknown squares ("?" in the label) are never marked wrong.
            let wrong = !unknownCells.contains(index) && piece != truthCells[index]
            let color = wrong ? CGColor(red: 1, green: 0.1, blue: 0.1, alpha: 1) : CGColor(red: 0.1, green: 0.3, blue: 1, alpha: 1)
            drawText(context, text, at: CGPoint(x: target.minX + 3, y: target.minY + 3), size: max(10, target.width * 0.16), color: color)
            if wrong {
                let truth = truthCells[index].map { String($0.fenCharacter) } ?? "·"
                drawText(context, "gt " + truth, at: CGPoint(x: target.minX + 3, y: target.maxY - max(10, target.width * 0.16) - 3),
                         size: max(10, target.width * 0.16), color: color)
            }
        }
        drawCaption(context, caption, height: captionHeight, top: CGFloat(height))
        return context.makeImage()
    }

    static func drawCaption(_ context: CGContext, _ lines: [String], height: CGFloat, top: CGFloat) {
        context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: top - height, width: CGFloat(context.width), height: height))
        for (i, line) in lines.enumerated() {
            drawText(context, line, at: CGPoint(x: 6, y: top - CGFloat(18 * (i + 1))), size: 13,
                     color: CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        }
    }

    static func drawText(_ context: CGContext, _ text: String, at point: CGPoint, size: CGFloat, color: CGColor) {
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        // Background box for legibility.
        let bounds = CTLineGetBoundsWithOptions(line, [])
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.75))
        context.fill(CGRect(x: point.x - 1, y: point.y - 2, width: bounds.width + 2, height: size + 2))
        context.textPosition = point
        CTLineDraw(line, context)
    }
}
