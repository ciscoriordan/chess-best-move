import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

/// Covers drawn over the board that the plain foreign-side rule cannot see, and the board's own
/// tints, which must never be read as covers. The three cover shapes here are the three
/// mechanisms found on build/stress/covered on 2026-09-17: a cover whose color lies between the
/// two square colors, a cover whose color equals one square color, and a translucent cover.
@Suite("Detector: covers the plain rule misses")
struct DetectorCoverMechanismTests {
    static func coverRecognizer() -> BoardRecognizer {
        BoardRecognizer(classifier: FixedClassifier(displayPieces: [Piece?](repeating: nil, count: 64)),
                        readsCoordinateText: false)
    }

    static let cell = 100.0
    static let boardRect = CGRect(x: 0, y: 400, width: 8 * cell, height: 8 * cell)

    /// A screen with a board and everything drawn over it by `draw`, in cell units measured from
    /// the board's top-left corner.
    static func screen(light: RGB = SyntheticBoard.greenLight, dark: RGB = SyntheticBoard.greenDark,
                       tints: Set<Int> = [], draw: (DetectorScreen) -> Void = { _ in }) -> DetectorScreen {
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(boardRect, light: light, dark: dark, pieces: Set(0..<16).union(48..<64), tints: tints)
        draw(screen)
        return screen
    }

    /// A rectangle in cell units from the board's top-left corner.
    static func cells(x: Double, y: Double, width: Double, height: Double) -> CGRect {
        CGRect(x: boardRect.minX + x * cell, y: boardRect.minY + y * cell, width: width * cell, height: height * cell)
    }

    static func covered(_ screen: DetectorScreen) throws -> Set<Int> {
        let detection = try #require(BoardDetector.detect(screen.rgba))
        return Set(BoardOcclusion.coveredCells(detection, image: screen.rgba))
    }

    /// An opaque card whose color lies exactly between the two square colors is foreign on
    /// neither parity: before 2026-09-17 nothing was reported and the hidden squares shipped at
    /// confidence 1.00 (build/stress/covered covered_00017_video, covered_00149_video).
    @Test func midToneCoverIsFound() throws {
        let midTone = SyntheticBoard.greenLight * 0.5 + SyntheticBoard.greenDark * 0.5
        let screen = Self.screen { $0.fill(Self.cells(x: 1.4, y: 2.3, width: 3.2, height: 2.4), midTone) }
        let covered = try Self.covered(screen)
        // The cells fully under the card (columns 2-3, rows 3-4).
        for row in 3...3 {
            for column in 2...3 {
                #expect(covered.contains(row * 8 + column), "cell \(row * 8 + column) not reported: \(covered.sorted())")
            }
        }
        #expect(!covered.contains(0) && !covered.contains(63))
        let analysis = try Self.coverRecognizer().analyze(screen.cgImage)
        #expect(analysis.doubts.contains { $0.hasPrefix("squares covered") }, "\(analysis.doubts)")
        #expect(analysis.displayConfidences[27] == BoardReadability.hiddenSquareConfidence)
    }

    /// A white card over a low-contrast theme whose light squares are white too: the light
    /// squares under it show their own color exactly, which the deviation guard rejected
    /// (covered_00077_video).
    @Test func coverMatchingOneSquareColorIsFound() throws {
        let screen = Self.screen(light: RGB(255, 255, 255), dark: RGB(252, 216, 221)) {
            $0.fill(Self.cells(x: 0.6, y: 1.7, width: 3.3, height: 2.6), RGB(255, 255, 255))
        }
        let covered = try Self.covered(screen)
        for cell in [17, 18, 19, 25, 26, 27] {
            #expect(covered.contains(cell), "cell \(cell) not reported: \(covered.sorted())")
        }
        #expect(!covered.contains(63))
    }

    /// A dark toast at 70% opacity over part of a row: the two square colors still show through,
    /// so the two sides along a shared edge are not one color (covered_00128_toast).
    @Test func translucentCoverIsFound() throws {
        let screen = Self.screen { $0.fill(Self.cells(x: 1.1, y: 3.25, width: 5.8, height: 0.62), RGB(30, 30, 30), alpha: 0.7) }
        let covered = try Self.covered(screen)
        for cell in [26, 27, 28, 29] {
            #expect(covered.contains(cell), "cell \(cell) not reported: \(covered.sorted())")
        }
        #expect(!covered.contains(0) && !covered.contains(63))
    }

    /// The board's own marks stop at the cell edges, however strong they are: five red
    /// right-click marks on touching squares are not a cover (a real holdout screenshot has
    /// exactly this, and the naive relaxations reported it as one).
    @Test func strongMarksOnTouchingSquaresAreNotACover() throws {
        for alpha in [0.55, 0.8, 0.95] {
            let screen = Self.screen { screen in
                for cell in [59, 61, 52, 51, 53] {
                    screen.fill(Self.cells(x: Double(cell % 8), y: Double(cell / 8), width: 1, height: 1),
                                RGB(235, 97, 80), alpha: alpha)
                }
            }
            #expect(try Self.covered(screen).isEmpty, "alpha \(alpha)")
        }
    }

    /// A premove tint on two touching squares of opposite colors. At 60% it is not a cover at
    /// all; at 90% it looks nearly the same on both square colors, and the rule as it stood
    /// before the extended tests already reported it (two such images in build/stress/premove).
    /// What the extended tests must not do is add any square of their own on top of that.
    @Test func strongPremoveTintAddsNothingBeyondThePlainRule() throws {
        for alpha in [0.6, 0.9] {
            let screen = Self.screen { screen in
                for cell in [28, 36] {
                    screen.fill(Self.cells(x: Double(cell % 8), y: Double(cell / 8), width: 1, height: 1),
                                RGB(180, 60, 60), alpha: alpha)
                }
            }
            let detection = try #require(BoardDetector.detect(screen.rgba))
            let plain = Set(BoardOcclusion.coveredCells(detection, image: screen.rgba, parameters: .plain))
            #expect(Set(BoardOcclusion.coveredCells(detection, image: screen.rgba)) == plain, "alpha \(alpha)")
            if alpha == 0.6 { #expect(plain.isEmpty) }
        }
    }

    /// The rule reported before the round-4 change keeps working: an opaque near-black card and
    /// a white banner, and the last-move tints stay clear.
    @Test func plainCoversStillFound() throws {
        let dark = Self.screen { $0.fill(Self.cells(x: 1.3, y: 2.4, width: 4.2, height: 2.3), RGB(38, 36, 33)) }
        #expect(try Self.covered(dark).contains(27))
        let white = Self.screen { $0.fill(Self.cells(x: 0.4, y: 3.3, width: 7.2, height: 1.4), RGB(255, 255, 255)) }
        #expect(try Self.covered(white).contains(28))
        #expect(try Self.covered(Self.screen(tints: [52, 44, 13, 21])).isEmpty)
    }

    /// The parameters are a set: the extended tests only report a cover that shows an edge cutting
    /// across cells, so with that requirement removed the mid-tone card is found even when it is
    /// drawn exactly on the grid, and a strong grid-aligned tint is reported too. This pins which
    /// threshold does the separating.
    @Test func gridAlignedCoversNeedTheCutEdgeTestOff() throws {
        let midTone = SyntheticBoard.greenLight * 0.5 + SyntheticBoard.greenDark * 0.5
        let aligned = Self.screen { $0.fill(Self.cells(x: 2, y: 3, width: 2, height: 2), midTone) }
        let detection = try #require(BoardDetector.detect(aligned.rgba))
        #expect(BoardOcclusion.coveredCells(detection, image: aligned.rgba).isEmpty)
        var loose = BoardOcclusion.Parameters()
        loose.minimumFringeSides = 0
        loose.minimumSplitCells = 0
        #expect(Set(BoardOcclusion.coveredCells(detection, image: aligned.rgba, parameters: loose)) == [26, 27, 34, 35])
    }
}
