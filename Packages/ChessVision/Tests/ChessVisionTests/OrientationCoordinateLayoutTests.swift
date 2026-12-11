import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

/// Coordinate labels in the three placements the reader searches, drawn with Core Text on a
/// flat board: chess.com corners, lichess corners and labels outside the board.
@Suite("Orientation: coordinate label placements")
struct OrientationCoordinateLayoutTests {
    static let cell: CGFloat = 120
    static let origin = CGPoint(x: 90, y: 160)

    /// Draws the labels for `whiteAtBottom` in `layout` and returns the image and detection.
    func render(_ layout: CoordinateReader.LabelLayout, whiteAtBottom: Bool) -> (RGBAImage, BoardDetection) {
        let cell = Self.cell, origin = Self.origin
        let canvas = OrientationCanvas(width: Int(origin.x + 8 * cell + 90), height: Int(origin.y + 8 * cell + 160))
        canvas.board(origin: origin, cell: cell)
        let files = Array(whiteAtBottom ? "abcdefgh" : "hgfedcba").map(String.init)
        let ranks = Array(whiteAtBottom ? "87654321" : "12345678").map(String.init)
        let size = cell * 0.2
        func otherColor(row: Int, column: Int) -> RGB {
            (row + column) % 2 == 0 ? SyntheticBoard.greenDark : SyntheticBoard.greenLight
        }
        for index in 0..<8 {
            let letter = files[index], digit = ranks[index]
            let letterSize = OrientationCanvas.textSize(letter, size: size, bold: true)
            let digitSize = OrientationCanvas.textSize(digit, size: size, bold: true)
            switch layout {
            case .insideDigitsLeft:
                canvas.text(letter, at: CGPoint(x: origin.x + (CGFloat(index) + 0.93) * cell - letterSize.width,
                                                y: origin.y + 7.95 * cell - letterSize.height),
                            size: size, color: otherColor(row: 7, column: index), bold: true)
                canvas.text(digit, at: CGPoint(x: origin.x + 0.06 * cell, y: origin.y + (CGFloat(index) + 0.05) * cell),
                            size: size, color: otherColor(row: index, column: 0), bold: true)
            case .insideDigitsRight:
                canvas.text(letter, at: CGPoint(x: origin.x + (CGFloat(index) + 0.06) * cell,
                                                y: origin.y + 7.95 * cell - letterSize.height),
                            size: size, color: otherColor(row: 7, column: index), bold: true)
                canvas.text(digit, at: CGPoint(x: origin.x + 7.94 * cell - digitSize.width, y: origin.y + (CGFloat(index) + 0.05) * cell),
                            size: size, color: otherColor(row: index, column: 7), bold: true)
            case .outside:
                let gray = RGB(190, 189, 185)
                canvas.text(letter, at: CGPoint(x: origin.x + (CGFloat(index) + 0.5) * cell - letterSize.width / 2,
                                                y: origin.y + 8.2 * cell),
                            size: size, color: gray, bold: true)
                canvas.text(digit, at: CGPoint(x: origin.x - 0.3 * cell - digitSize.width / 2,
                                               y: origin.y + (CGFloat(index) + 0.5) * cell - digitSize.height / 2),
                            size: size, color: gray, bold: true)
            }
        }
        return (canvas.image, .flatGreen(origin: origin, cell: cell))
    }

    @Test(arguments: CoordinateReader.LabelLayout.allCases)
    func labelsAreFoundAndPointTheRightWay(layout: CoordinateReader.LabelLayout) {
        for whiteAtBottom in [true, false] {
            let (image, detection) = render(layout, whiteAtBottom: whiteAtBottom)
            let glyphs = CoordinateReader.glyphs(image, detection: detection)
            #expect(glyphs.layout == layout, "\(layout) white at bottom \(whiteAtBottom): read as \(String(describing: glyphs.layout))")
            #expect(glyphs.letters.compactMap { $0 }.count >= 6 && glyphs.digits.compactMap { $0 }.count >= 6,
                    "\(layout): \(glyphs.letters.compactMap { $0 }.count) letters, \(glyphs.digits.compactMap { $0 }.count) digits")
            let shapes = CoordinateReader.shapeLogOdds(letters: glyphs.letters, digits: glyphs.digits)
            #expect(shapes != 0 && (shapes > 0) == whiteAtBottom, "\(layout) white at bottom \(whiteAtBottom): shapes \(shapes)")
        }
    }

    /// Text below the board that is not a row of labels (a player name) is not read as labels.
    @Test func unalignedTextOutsideIsIgnored() {
        let cell = Self.cell, origin = Self.origin
        let canvas = OrientationCanvas(width: Int(origin.x + 8 * cell + 90), height: Int(origin.y + 8 * cell + 160))
        canvas.board(origin: origin, cell: cell)
        let offsets: [CGFloat] = [8.1, 8.35, 8.15, 8.4, 8.05, 8.3, 8.2, 8.45]
        for (index, letter) in "Magnus12".enumerated() {
            canvas.text(String(letter), at: CGPoint(x: origin.x + (CGFloat(index) + 0.4) * cell, y: origin.y + offsets[index] * cell),
                        size: cell * 0.22, color: RGB(230, 230, 230), bold: true)
        }
        let glyphs = CoordinateReader.glyphs(canvas.image, detection: .flatGreen(origin: origin, cell: cell))
        #expect(glyphs.letters.allSatisfy { $0 == nil }, "found \(glyphs.letters.compactMap { $0 }.count) letters")
    }
}
