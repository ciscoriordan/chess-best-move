import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

private func sq(_ name: String) -> Square { Square(name)! }

@Suite("Display grid")
struct DisplayGridTests {
    @Test func mapping() {
        #expect(DisplayGrid.square(row: 7, column: 0, whiteAtBottom: true) == sq("a1"))
        #expect(DisplayGrid.square(row: 0, column: 7, whiteAtBottom: true) == sq("h8"))
        #expect(DisplayGrid.square(row: 7, column: 0, whiteAtBottom: false) == sq("h8"))
        #expect(DisplayGrid.square(row: 0, column: 0, whiteAtBottom: false) == sq("h1"))
        for white in [true, false] {
            for index in 0..<64 {
                let square = Square(index: index)!
                let cell = DisplayGrid.cell(of: square, whiteAtBottom: white)
                #expect(DisplayGrid.square(row: cell / 8, column: cell % 8, whiteAtBottom: white) == square)
            }
            let values = Array(0..<64)
            #expect(DisplayGrid.toSquares(DisplayGrid.toCells(values, whiteAtBottom: white), whiteAtBottom: white) == values)
        }
    }
}

@Suite("Orientation heuristics")
struct OrientationTests {
    func cells(_ fen: String, whiteAtBottom: Bool) -> [Piece?] {
        DisplayGrid.toCells(pieces(fen: fen), whiteAtBottom: whiteAtBottom)
    }

    @Test func startPosition() {
        let start = Position.start.board
        for white in [true, false] {
            let display = DisplayGrid.toCells(start, whiteAtBottom: white)
            let odds = OrientationEstimator.startPositionLogOdds(displayPieces: display)
            #expect(white ? odds > 5 : odds < -5)
            #expect(white ? OrientationEstimator.pieceLogOdds(displayPieces: display) > 5
                          : OrientationEstimator.pieceLogOdds(displayPieces: display) < -5)
        }
        // A middlegame is not the start position.
        let middle = cells("r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N2N2/PP2BPPP/R2QKB1R", whiteAtBottom: true)
        #expect(OrientationEstimator.startPositionLogOdds(displayPieces: middle) == 0)
    }

    @Test(arguments: [
        "r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N2N2/PP2BPPP/R2QKB1R",   // queen's gambit middlegame
        "2r2rk1/pp3ppp/2n1b3/3p4/3P4/2PB1N2/P4PPP/R4RK1",           // both castled kingside
        "8/5pk1/6p1/7p/7P/6P1/5PK1/8",                              // pawn endgame
        "r4rk1/1pp2ppp/p1np4/4p3/2B1P1b1/2NP1N2/PPP2PPP/R4RK1",
    ])
    func piecePriorsFollowPawnsAndKings(fen: String) {
        let white = OrientationEstimator.pieceLogOdds(displayPieces: cells(fen, whiteAtBottom: true))
        let black = OrientationEstimator.pieceLogOdds(displayPieces: cells(fen, whiteAtBottom: false))
        #expect(white > 1, "white at bottom: \(white)")
        #expect(black < -1, "black at bottom: \(black)")
        #expect(abs(white + black) < 1e-9)   // the two orientations are mirror images
    }

    @Test func emptyBoardHasNoEvidence() {
        #expect(OrientationEstimator.pieceLogOdds(displayPieces: [Piece?](repeating: nil, count: 64)) == 0)
        var evidence = OrientationEvidence()
        let (white, confidence) = OrientationEstimator.decide(evidence)
        #expect(white && confidence == 0.5)
        evidence.glyphShapes = -4
        evidence.piecePlacement = 1
        let (white2, confidence2) = OrientationEstimator.decide(evidence)
        #expect(!white2 && confidence2 > 0.9)
    }

    @Test func pawnPushDirection() {
        // White pawn moved e2-e4; with white at the bottom it moved up the screen.
        let board = pieces(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")
        for white in [true, false] {
            let display = DisplayGrid.toCells(board, whiteAtBottom: white)
            let tinted = [DisplayGrid.cell(of: sq("e2"), whiteAtBottom: white), DisplayGrid.cell(of: sq("e4"), whiteAtBottom: white)]
            let odds = OrientationEstimator.lastMoveLogOdds(tintedCells: tinted, displayPieces: display)
            #expect(white ? odds > 0 : odds < 0)
        }
    }

    @Test func castlingGeometry() {
        // White castled kingside, highlighted as king start + rook start.
        let board = pieces(fen: "r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1")
        for white in [true, false] {
            let display = DisplayGrid.toCells(board, whiteAtBottom: white)
            let tinted = [DisplayGrid.cell(of: sq("e1"), whiteAtBottom: white), DisplayGrid.cell(of: sq("h1"), whiteAtBottom: white)]
            let odds = OrientationEstimator.lastMoveLogOdds(tintedCells: tinted, displayPieces: display)
            #expect(white ? odds > 0 : odds < 0)
        }
    }
}

@Suite("Highlights and last move")
struct HighlightTests {
    /// A detection with flat green cells and the given tinted display cells.
    func detection(tinted: [Int: RGB], light: RGB = SyntheticBoard.greenLight, dark: RGB = SyntheticBoard.greenDark,
                   noise: Double = 0) -> BoardDetection {
        var colors: [RGB] = []
        var state: UInt64 = 12345
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 33) / Double(1 << 31) - 0.5
        }
        for cell in 0..<64 {
            var base = (cell / 8 + cell % 8) % 2 == 0 ? light : dark
            base = base + RGB(random() * noise, random() * noise, random() * noise)
            if let tint = tinted[cell] {
                base = base * 0.5 + tint * 0.5
            }
            colors.append(base)
        }
        return BoardDetection(originX: 0, originY: 0, cellSize: 100, score: 0.9, lightColor: light, darkColor: dark, cellColors: colors)
    }

    @Test func twoYellowSquares() {
        let yellow = RGB(hex: 0xFFFF33)
        let result = HighlightDetector.analyze(detection(tinted: [52: yellow, 36: yellow], noise: 6))
        #expect(Set(result.tinted) == [52, 36])
    }

    @Test func noHighlight() {
        #expect(HighlightDetector.analyze(detection(tinted: [:], noise: 8)).tinted.isEmpty)
    }

    @Test func themeSpecificTintIsFoundWithoutAssumingYellow() {
        // Teal on a wood board, as in Game Review screenshots.
        let wood = (RGB(hex: 0xE8C19A), RGB(hex: 0x794427))
        let teal = RGB(hex: 0x26C2A3)
        let result = HighlightDetector.analyze(detection(tinted: [9: teal, 18: teal], light: wood.0, dark: wood.1, noise: 10))
        #expect(Set(result.tinted) == [9, 18])
    }

    @Test func threeSquaresWithSelection() {
        let yellow = RGB(hex: 0xFFFF33)
        let result = HighlightDetector.analyze(detection(tinted: [12: yellow, 28: yellow, 62: yellow], noise: 4))
        #expect(Set(result.tinted) == [12, 28, 62])
    }

    @Test func normalMoveFromAndTo() throws {
        // 1. e4: e2 empty, e4 holds the pawn.
        let board = pieces(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")
        let resolution = try #require(LastMoveResolver.resolve(tinted: [sq("e4"), sq("e2")], board: board))
        #expect(resolution.from == sq("e2") && resolution.to == sq("e4") && resolution.mover == .white)
    }

    @Test func castlingKingAndRookStartSquares() throws {
        let board = pieces(fen: "r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1")
        let resolution = try #require(LastMoveResolver.resolve(tinted: [sq("h1"), sq("e1")], board: board))
        #expect(resolution.from == sq("e1") && resolution.to == sq("g1") && resolution.mover == .white)
        #expect(Set(resolution.highlighted) == [sq("e1"), sq("h1")])

        let queenside = pieces(fen: "2kr1bnr/pppq1ppp/2np4/4p3/4P3/2NP1N2/PPP2PPP/R1BQKB1R")
        let long = try #require(LastMoveResolver.resolve(tinted: [sq("a8"), sq("e8")], board: queenside))
        #expect(long.from == sq("e8") && long.to == sq("c8") && long.mover == .black)
    }

    @Test func castlingKingFromAndTo() throws {
        let board = pieces(fen: "r1bqkb1r/pppp1ppp/2n2n2/4p3/2B1P3/5N2/PPPP1PPP/RNBQ1RK1")
        let resolution = try #require(LastMoveResolver.resolve(tinted: [sq("e1"), sq("g1")], board: board))
        #expect(resolution.from == sq("e1") && resolution.to == sq("g1"))
    }

    @Test func selectedPieceIsNotTheMove() throws {
        // Black played ...Nf6 (g8-f6); White has selected the knight on c3.
        let board = pieces(fen: "rnbqkb1r/pppppppp/5n2/8/3P4/2N5/PPP1PPPP/R1BQKBNR")
        let resolution = try #require(LastMoveResolver.resolve(tinted: [sq("c3"), sq("g8"), sq("f6")], board: board))
        #expect(resolution.from == sq("g8") && resolution.to == sq("f6") && resolution.mover == .black)
    }

    @Test func zeroOrOneSquare() {
        let board = Position.start.board
        #expect(LastMoveResolver.resolve(tinted: [], board: board) == nil)
        #expect(LastMoveResolver.resolve(tinted: [sq("e2")], board: board) == nil)
        // Two occupied squares cannot be a move.
        #expect(LastMoveResolver.resolve(tinted: [sq("e2"), sq("d2")], board: board) == nil)
    }

    @Test func plausibility() {
        let knight = Piece(color: .white, kind: .knight)
        #expect(LastMoveResolver.isPlausible(knight, from: sq("g1"), to: sq("f3")))
        #expect(!LastMoveResolver.isPlausible(knight, from: sq("g1"), to: sq("g3")))
        let pawn = Piece(color: .black, kind: .pawn)
        #expect(LastMoveResolver.isPlausible(pawn, from: sq("e7"), to: sq("e5")))
        #expect(!LastMoveResolver.isPlausible(pawn, from: sq("e5"), to: sq("e7")))
        // Promotion: a queen appearing on the last rank from the seventh.
        #expect(LastMoveResolver.isPlausible(Piece(color: .white, kind: .queen), from: sq("b7"), to: sq("a8")))
        #expect(LastMoveResolver.isPlausible(Piece(color: .white, kind: .knight), from: sq("h7"), to: sq("h8")))
    }
}

@Suite("Side to move")
struct SideToMoveTests {
    @Test func lastMoveHighlightDecides() {
        let board = pieces(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")
        let (side, source) = SideToMoveRule.infer(board: board, lastMover: .white, whiteAtBottom: true)
        #expect(side == .black && source == .lastMoveHighlight)
    }

    @Test func bottomPlayerDefault() {
        let board = pieces(fen: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R")
        #expect(SideToMoveRule.infer(board: board, lastMover: nil, whiteAtBottom: true) == (.white, .bottomPlayerDefault))
        #expect(SideToMoveRule.infer(board: board, lastMover: nil, whiteAtBottom: false) == (.black, .bottomPlayerDefault))
    }

    @Test func startPositionIsWhiteToMove() {
        // Reported as its own source, not as the bottom player: Black is at the bottom here and
        // White is still to move, by the rules of chess rather than by assumption.
        #expect(SideToMoveRule.infer(board: Position.start.board, lastMover: nil, whiteAtBottom: false)
            == (.white, .startPosition))
    }

    @Test func checkRuleDecidesWhicheverWayTheBoardIsRound() {
        // Black is in check from the bishop on b5, so Black must be to move: the opponent's move
        // cannot have left its own king attacked.
        let board = pieces(fen: "rnbqkbnr/ppp2ppp/8/1B1pp3/4P3/8/PPPP1PPP/RNBQK1NR")
        // White at the bottom would be assumed to move, but Black is in check: flip.
        #expect(SideToMoveRule.infer(board: board, lastMover: nil, whiteAtBottom: true) == (.black, .checkRule))
        // With Black at the bottom the assumption already says Black; the same rule confirms it,
        // which is why the source is the check rule and not the bottom-player default.
        #expect(SideToMoveRule.infer(board: board, lastMover: nil, whiteAtBottom: false) == (.black, .checkRule))
        let confirmed = SideToMoveRule.decide(board: board, lastMove: nil, runningClockAtTop: nil, whiteAtBottom: false)
        #expect(confirmed.doubts.isEmpty, "a side to move the rules of chess settle needs no doubt: \(confirmed.doubts)")
    }

    @Test func checkRuleOverridesAContradictoryHighlight() {
        let board = pieces(fen: "rnbqkbnr/ppp2ppp/8/1B1pp3/4P3/8/PPPP1PPP/RNBQK1NR")
        #expect(SideToMoveRule.infer(board: board, lastMover: .black, whiteAtBottom: true) == (.black, .checkRule))
        #expect(SideToMoveRule.infer(board: board, lastMover: .white, whiteAtBottom: true) == (.black, .lastMoveHighlight))
    }
}

@Suite("FEN assembly")
struct PositionAssemblyTests {
    @Test func castlingRightsFromHomeSquares() {
        let board = pieces(fen: "r3k2r/pppq1ppp/2npbn2/4p3/4P3/2NPBN2/PPPQ1PPP/R3K1R1")
        let position = PositionAssembler.position(pieces: board, sideToMove: .white, lastMove: nil)
        #expect(position.fen == "r3k2r/pppq1ppp/2npbn2/4p3/4P3/2NPBN2/PPPQ1PPP/R3K1R1 w Qkq - 0 1")
    }

    @Test func enPassantAfterDoublePush() {
        // Black just played ...d7-d5 next to the white pawn on e5.
        let board = pieces(fen: "rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR")
        let position = PositionAssembler.position(pieces: board, sideToMove: .white, lastMove: (sq("d7"), sq("d5")))
        #expect(position.fen == "rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 1")
        // No capturing pawn: no en passant square.
        let quiet = pieces(fen: "rnbqkbnr/ppp1pppp/8/3p4/4P3/8/PPPP1PPP/RNBQKBNR")
        let other = PositionAssembler.position(pieces: quiet, sideToMove: .white, lastMove: (sq("d7"), sq("d5")))
        #expect(other.enPassant == nil)
    }

    @Test func resultPositionUsesSuggestedSide() throws {
        let image = try #require(RGBAImage(width: 8, height: 8, data: [UInt8](repeating: 0, count: 256)).makeCGImage())
        let board = pieces(fen: "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R")
        let result = RecognitionResult(
            boardRect: .zero, boardImage: image, whiteAtBottom: true, orientationConfidence: 0.9, pieces: board,
            squareConfidences: [Float](repeating: 1, count: 64), highlightedSquares: [sq("g1"), sq("f3")],
            lastMove: (sq("g1"), sq("f3")), suggestedSideToMove: .black, sideToMoveSource: .lastMoveHighlight)
        #expect(result.position().fen == "rnbqkbnr/pppp1ppp/8/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R b KQkq - 0 1")
    }
}

@Suite("Piece consistency repair")
struct PieceConsistencyTests {
    /// Certain predictions for `fen` shown with white at the bottom, then `overrides` per square:
    /// the listed labels and probabilities (the rest of the mass spread over the other classes).
    func predictions(_ fen: String, overrides: [String: [(Piece?, Float)]] = [:]) -> [CellPrediction] {
        var cells = DisplayGrid.toCells(pieces(fen: fen), whiteAtBottom: true).map { CellPrediction.certain($0) }
        for (name, labels) in overrides {
            let cell = DisplayGrid.cell(of: sq(name), whiteAtBottom: true)
            let rest = (1 - labels.map(\.1).reduce(0, +)) / Float(13 - labels.count)
            var p = [Float](repeating: rest, count: 13)
            for (piece, probability) in labels { p[PieceClasses.index(of: piece)] = probability }
            cells[cell] = CellPrediction(probabilities: p)
        }
        return cells
    }

    func label(_ result: (pieces: [Piece?], confidences: [Float], repairs: [PieceRepair]), _ name: String) -> Piece? {
        result.pieces[DisplayGrid.cell(of: sq(name), whiteAtBottom: true)]
    }

    let whiteQueen = Piece(color: .white, kind: .queen), whiteKing = Piece(color: .white, kind: .king)
    let blackKing = Piece(color: .black, kind: .king), whiteBishop = Piece(color: .white, kind: .bishop)
    let blackBishop = Piece(color: .black, kind: .bishop)

    @Test func legalPositionsAreNeverChanged() {
        #expect(PieceConsistency.violations(DisplayGrid.toCells(Position.start.board, whiteAtBottom: true)) == 0)
        #expect(PieceConsistency.violations(DisplayGrid.toCells(Position.start.board, whiteAtBottom: false)) == 0)
        // Uncertain but legal: nothing to repair.
        let result = PieceConsistency.repair(predictions("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR",
                                                         overrides: ["d1": [(whiteQueen, 0.55), (whiteKing, 0.40)]]))
        #expect(result.repairs.isEmpty)
    }

    @Test func queenReadAsSecondKing() {
        // Luca-style queen misread: d1 says king 0.55, queen 0.3; the real king on e1 is certain.
        let result = PieceConsistency.repair(predictions("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR",
                                                         overrides: ["d1": [(whiteKing, 0.55), (whiteQueen, 0.30)]]))
        #expect(label(result, "d1") == whiteQueen)
        #expect(label(result, "e1") == whiteKing)
        #expect(result.repairs.count == 1)
        // The relabeled square is reported with its (low) probability.
        #expect(abs(result.confidences[DisplayGrid.cell(of: sq("d1"), whiteAtBottom: true)] - 0.30) < 1e-6)
    }

    @Test func kingInTheWrongColorAndPhantomKing() {
        let colorFlip = PieceConsistency.repair(predictions("6k1/5ppp/8/8/8/8/5PPP/6K1",
                                                            overrides: ["g8": [(whiteKing, 0.85), (blackKing, 0.08)]]))
        #expect(label(colorFlip, "g8") == blackKing)
        let phantom = PieceConsistency.repair(predictions("6k1/5ppp/8/8/8/8/5PPP/6K1",
                                                          overrides: ["c6": [(blackKing, 0.34), (nil, 0.32)]]))
        #expect(label(phantom, "c6") == nil)
    }

    @Test func promotedPiecesNeedMissingPawns() {
        // Eight white pawns, so a third bishop (two on dark squares) is impossible; the brown
        // black bishop on f8 read as white is repaired.
        let fen = "rnbqk1nr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR"
        let result = PieceConsistency.repair(predictions(fen, overrides: ["f8": [(whiteBishop, 0.62), (blackBishop, 0.32)]]))
        #expect(label(result, "f8") == blackBishop)
        // With a pawn missing the promotion is possible, and the reading stands.
        let promoted = PieceConsistency.repair(predictions("rnbqk1nr/pppp1ppp/8/4p3/4P3/8/PPP2PPP/RNBQKBNR",
                                                           overrides: ["f8": [(whiteBishop, 0.62), (blackBishop, 0.32)]]))
        #expect(promoted.repairs.isEmpty)
    }

    @Test func confidentErrorsAndCertainLabelsAreLeftAlone() {
        // Runner-up far below the best: no repair, the position stays impossible.
        let result = PieceConsistency.repair(predictions("6k1/5ppp/8/8/8/8/5PPP/6K1",
                                                         overrides: ["g8": [(whiteKing, 0.95), (blackKing, 0.01)]]))
        #expect(result.repairs.isEmpty)
        #expect(PieceConsistency.violations(result.pieces) > 0)
        // One-hot predictions (ground truth) are never relabeled, even when impossible.
        let twoKings = PieceConsistency.repair(predictions("6k1/8/8/8/8/8/8/5KK1"))
        #expect(twoKings.repairs.isEmpty)
    }

    @Test func pawnOnBackRank() {
        let rook = Piece(color: .white, kind: .rook), pawn = Piece(color: .white, kind: .pawn)
        let result = PieceConsistency.repair(predictions("6k1/5ppp/8/8/8/8/5PPP/R5K1",
                                                         overrides: ["a1": [(pawn, 0.6), (rook, 0.3)]]))
        #expect(label(result, "a1") == rook)
    }
}
