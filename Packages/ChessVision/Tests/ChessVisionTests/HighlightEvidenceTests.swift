import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

private func sq(_ name: String) -> Square { Square(name)! }

/// What the last move is read from beyond the two clearest tints: a game-over marker on both
/// kings, a tint too faint for the threshold, and the third square reported as a selected piece.
@Suite("Highlights: markers, faint tints and selections")
struct HighlightEvidenceTests {
    /// A board of one light and one dark color, `tints` blended over the cells that carry them.
    /// `noise` is a fixed pseudo-random wobble per cell, so texture is the same on every run.
    static func detection(_ tints: [Int: (RGB, Double)], light: RGB = SyntheticBoard.greenLight,
                          dark: RGB = SyntheticBoard.greenDark, noise: Double = 0) -> BoardDetection {
        var colors: [RGB] = []
        var state: UInt64 = 99
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31) - 0.5
        }
        for cell in 0..<64 {
            var color = (cell / 8 + cell % 8) % 2 == 0 ? light : dark
            color = color + RGB(random() * noise, random() * noise, random() * noise)
            if let (tint, alpha) = tints[cell] { color = color * (1 - alpha) + tint * alpha }
            colors.append(color)
        }
        return BoardDetection(originX: 0, originY: 0, cellSize: 100, score: 0.9,
                              lightColor: light, darkColor: dark, cellColors: colors)
    }

    /// A finished game tints both kings' squares in the result color (a green "Winner" pill, a red
    /// "Abandon" one). Neither square is part of the last move, and neither is a selected piece.
    @Test func aGameOverMarkerOnBothKingsIsNotTheMove() throws {
        // White king g1, black king g8; the last move was a3-e7 (a bishop), tinted yellow.
        let board = pieces(fen: "6k1/4B3/8/8/8/8/8/6K1")
        let candidates = [sq("g8"), sq("g1"), sq("a3"), sq("e7")]
        let apart = 0.6, together = 0.0
        let distances: [[Double]] = [[0, apart, apart, apart], [apart, 0, apart, apart],
                                     [apart, apart, 0, together], [apart, apart, together, 0]]
        let markers = LastMoveResolver.resultMarkers(candidates, board: board, distance: { distances[$0][$1] })
        #expect(markers == [0, 1])
        let resolution = try #require(LastMoveResolver.resolve(tinted: candidates, tintDistances: distances,
                                                               board: board, bottomColor: .white))
        #expect(resolution.from == sq("a3") && resolution.to == sq("e7"))
        #expect(resolution.selected == nil, "a marker was reported as the selected piece")
        #expect(resolution.highlighted == [sq("a3"), sq("e7")])
    }

    /// The move that ended the game often ends on the king's own square, and the result tint is
    /// drawn over it. The move is still read, across the two colors.
    @Test func aMoveEndingUnderAMarkerIsStillRead() throws {
        // Black king g6 with the result tint on it, White king g3 with the other one, and g5 the
        // square the black king came from, in the move's own color.
        let board = pieces(fen: "8/2N5/6k1/8/1R6/6K1/8/8")
        let candidates = [sq("g5"), sq("g6"), sq("g3")]
        let apart = 1.3
        let distances: [[Double]] = [[0, apart, apart], [apart, 0, 0.08], [apart, 0.08, 0]]
        #expect(LastMoveResolver.resultMarkers(candidates, board: board, distance: { distances[$0][$1] }) == [1, 2])
        let resolution = try #require(LastMoveResolver.resolve(tinted: candidates, tintDistances: distances,
                                                               board: board, bottomColor: .white))
        #expect(resolution.from == sq("g5") && resolution.to == sq("g6"))
    }

    /// A king tinted as part of the move or because the player selected it carries the move's own
    /// color, so it is no marker even when the other king is tinted too.
    @Test func kingsTintedInTheMovesOwnColorAreNoMarker() {
        let board = pieces(fen: "6k1/8/8/8/8/8/8/6K1")
        let candidates = [sq("g8"), sq("g1"), sq("a3")]
        let distances: [[Double]] = [[0, 0.002, 0.003], [0.002, 0, 0.001], [0.003, 0.001, 0]]
        #expect(LastMoveResolver.resultMarkers(candidates, board: board, distance: { distances[$0][$1] }).isEmpty)
    }

    /// A tint that covers the whole cell is uniform; texture, a piece or a glyph reaching into the
    /// ring changes one part of it.
    @Test func uniformityNeedsEverySideButOne() {
        let observed = RGB(180, 200, 70), base = RGB(119, 153, 82)
        let deviation = observed.distance(to: base)
        let tinted = [RGB(181, 201, 70), RGB(179, 199, 71), RGB(180, 200, 69), RGB(182, 202, 72)]
        #expect(HighlightDetector.isUniform(tinted, observed: observed, deviation: deviation))
        // One side covered by a piece: still uniform.
        var covered = tinted
        covered[1] = RGB(30, 30, 30)
        #expect(HighlightDetector.isUniform(covered, observed: observed, deviation: deviation))
        // Two sides elsewhere: texture, not a tint.
        var textured = tinted
        textured[1] = RGB(140, 170, 78)
        textured[2] = RGB(150, 176, 110)
        #expect(!HighlightDetector.isUniform(textured, observed: observed, deviation: deviation))
    }

    /// The same measure over real pixels: a tinted square's four ring sides all show the tint.
    @Test func aRenderedTintIsUniformOnEverySide() throws {
        let cell = 100.0
        let image = SyntheticBoard.render(width: 900, height: 900, board: CGRect(x: 50, y: 50, width: 800, height: 800),
                                          tintedCells: [36])
        let detection = BoardDetection(originX: 50, originY: 50, cellSize: cell, score: 0.9,
                                       lightColor: SyntheticBoard.greenLight, darkColor: SyntheticBoard.greenDark,
                                       cellColors: (0..<64).map { cell in
                                           let base = (cell / 8 + cell % 8) % 2 == 0 ? SyntheticBoard.greenLight : SyntheticBoard.greenDark
                                           return cell == 36 ? base * 0.5 + SyntheticBoard.highlight * 0.5 : base
                                       })
        let sides = HighlightDetector.ringSides(detection, image: image, cell: 36).compactMap { $0 }
        #expect(sides.count == 4)
        let observed = detection.cellColors[36]
        #expect(HighlightDetector.isUniform(sides, observed: observed,
                                            deviation: observed.distance(to: SyntheticBoard.greenDark)))
        // An untinted square beside it shows its own color on every side, so its deviation from
        // the tinted one is not uniform noise but the tint itself.
        let plain = HighlightDetector.ringSides(detection, image: image, cell: 37).compactMap { $0 }
        #expect(plain.count == 4)
        #expect(!HighlightDetector.isUniform(plain, observed: observed,
                                             deviation: observed.distance(to: SyntheticBoard.greenDark)))
    }

    /// A tint too faint for the threshold is offered as a candidate, not as a tinted square.
    @Test func faintCellsAreOfferedSeparately() throws {
        // The last move's yellow at a sixteenth of its usual opacity on both its squares: too
        // faint for the threshold the rest of the board sets, on a light square and a dark one.
        let yellow = RGB(255, 255, 51)
        let analysis = HighlightDetector.analyze(Self.detection([20: (yellow, 0.06), 28: (yellow, 0.06)]))
        #expect(analysis.tinted.isEmpty, "tinted \(analysis.tinted)")
        for cell in [20, 28] {
            #expect(analysis.cells[cell].strength > HighlightDetector.faintMinimumStrength
                    && analysis.cells[cell].strength < 1, "cell \(cell): \(analysis.cells[cell].strength)")
        }
        let first = try #require(analysis.candidates.firstIndex(of: 20))
        let second = try #require(analysis.candidates.firstIndex(of: 28))
        #expect(analysis.candidateFaint[first] && analysis.candidateFaint[second])
        #expect(analysis.candidateDistances.count == analysis.candidates.count)
        // Both squares carry one tint at one opacity, which is what the pair rule looks for.
        #expect(analysis.candidateDistances[first][second] < LastMoveResolver.faintPairRadius,
                "\(analysis.candidateDistances[first][second])")
    }

    /// The faint candidate is read as the move's other square when it carries the same tint, the
    /// move is one the piece could have made, and no third square carries that tint.
    @Test func aFaintPartnerCompletesTheMove() throws {
        // White at the bottom: cell 20 is e6, cell 28 is e5. A pawn moved e6-e5 (Black's).
        let board = pieces(fen: "4k3/8/8/4p3/8/8/8/4K3")
        let candidates = [sq("e6"), sq("e5")]
        let distances: [[Double]] = [[0, 0.004], [0.004, 0]]
        let resolution = try #require(LastMoveResolver.resolve(tinted: candidates, tintDistances: distances,
                                                               board: board, faint: [false, true], bottomColor: .white))
        #expect(resolution.from == sq("e6") && resolution.to == sq("e5") && resolution.mover == .black)
        // The same pair with a third square of that tint on the board: the color is not the move's
        // own, so the faint square says nothing.
        let third: [[Double]] = [[0, 0.004, 0.004], [0.004, 0, 0.004], [0.004, 0.004, 0]]
        #expect(LastMoveResolver.resolve(tinted: candidates + [sq("h4")], tintDistances: third, board: board,
                                         faint: [false, true, true], bottomColor: .white) == nil)
        // And a pair whose tints differ is not read either.
        #expect(LastMoveResolver.resolve(tinted: candidates, tintDistances: [[0, 0.2], [0.2, 0]], board: board,
                                         faint: [false, true], bottomColor: .white) == nil)
    }

    /// A move the piece could not have made, or one the position cannot have been reached by, is
    /// never read from a faint square.
    @Test func aFaintPairNeedsALegalMoveAndAPossiblePredecessor() {
        let board = pieces(fen: "4k3/8/8/4p3/8/8/8/4K3")
        let distances: [[Double]] = [[0, 0.004], [0.004, 0]]
        // A pawn cannot have come from a8.
        #expect(LastMoveResolver.resolve(tinted: [sq("a8"), sq("e5")], tintDistances: distances, board: board,
                                         faint: [false, true], bottomColor: .white) == nil)
        // Undoing "b4-a4" leaves the black king on a5 in check from the pawn on b4, so the pair is
        // squares the user marked rather than the move played.
        let marked = pieces(fen: "8/8/8/k7/pP6/8/8/4K3")
        #expect(LastMoveResolver.resolve(tinted: [sq("b4"), sq("a4")], tintDistances: distances, board: marked,
                                         faint: [true, false], bottomColor: .white) == nil)
    }

    /// A pair of tinted squares that reads as a move the piece could have made keeps its reading:
    /// the faint candidates are behind it, not beside it.
    @Test func aFaintPairDoesNotBeatACleanReading() throws {
        let board = pieces(fen: "4k3/8/8/4p3/2b5/8/8/4K3")
        // e6-e5 from two tinted squares, with a faint pair on c4 and f1 agreeing more closely.
        let tinted = [sq("e6"), sq("e5"), sq("f1"), sq("c4")]
        let distances: [[Double]] = [[0, 0.006, 0.3, 0.3], [0.006, 0, 0.3, 0.3],
                                     [0.3, 0.3, 0, 0.001], [0.3, 0.3, 0.001, 0]]
        let resolution = try #require(LastMoveResolver.resolve(tinted: tinted, tintDistances: distances, board: board,
                                                               faint: [false, false, true, true], bottomColor: .white))
        #expect(resolution.from == sq("e6") && resolution.to == sq("e5"))
    }

    /// The third square is reported as the selected piece only when it carries the move's own
    /// color. A square of another tint that happens to hold a piece of the side to move is not
    /// the selection, and is left out of the highlighted squares.
    @Test func aThirdSquareOfAnotherTintIsNoSelection() throws {
        // White played e2-e4; a3 holds a black rook, the piece Black could have selected.
        let board = pieces(fen: "4k3/r7/8/8/4P3/8/8/4K3")
        let tinted = [sq("e2"), sq("e4"), sq("a7")]
        func resolve(_ d: Double) -> LastMoveResolver.Resolution? {
            let distances: [[Double]] = [[0, 0.002, d], [0.002, 0, d], [d, d, 0]]
            return LastMoveResolver.resolve(tinted: tinted, tintDistances: distances, board: board, bottomColor: .white)
        }
        let selected = try #require(resolve(0.004))
        #expect(selected.selected == sq("a7"))
        let apart = try #require(resolve(0.2))
        #expect(apart.selected == nil, "a square of another tint was reported as the selected piece")
        #expect(Set(apart.highlighted) == [sq("e2"), sq("e4")])
    }
}
