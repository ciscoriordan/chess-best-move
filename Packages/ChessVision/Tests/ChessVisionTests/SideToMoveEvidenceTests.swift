import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

private func sq(_ name: String) -> Square { Square(name)! }

/// The side-to-move rule with the running clock, and the last-move readings it rests on:
/// premoves, a selected piece that could have come from the vacated square, implausible moves,
/// castling rights, cut-off cells and faint partner tints.
@Suite("Side to move: evidence and last move")
struct SideToMoveEvidenceTests {
    let board = pieces(fen: "r1bqkbnr/pppp1ppp/2n5/4p3/4P3/5N2/PPPP1PPP/RNBQKB1R")

    @Test func clockDecidesWithoutHighlight() {
        // Black at the bottom; the top (White) clock runs.
        let decision = SideToMoveRule.decide(board: board, lastMove: nil, runningClockAtTop: true, whiteAtBottom: false)
        #expect(decision == .init(side: .white, source: .runningClock, doubts: []))
        let bottom = SideToMoveRule.decide(board: board, lastMove: nil, runningClockAtTop: false, whiteAtBottom: false)
        #expect(bottom.side == .black && bottom.source == .runningClock)
    }

    /// A stepped-back game viewer or a frozen app: the clock follows the live game, the highlight
    /// the board shown (real_057, real_064).
    @Test func plausibleHighlightBeatsTheClock() {
        let move = SideToMoveRule.LastMove(mover: .black, isPlausible: true, description: "b8c6")
        let decision = SideToMoveRule.decide(board: board, lastMove: move, runningClockAtTop: false, whiteAtBottom: true)
        #expect(decision == .init(side: .white, source: .lastMoveHighlight, doubts: []))
    }

    @Test func implausibleHighlightIsDoubted() {
        let move = SideToMoveRule.LastMove(mover: .white, isPlausible: false, description: "g7d8")
        let alone = SideToMoveRule.decide(board: board, lastMove: move, runningClockAtTop: nil, whiteAtBottom: true)
        #expect(alone.side == .black && alone.source == .lastMoveHighlight && alone.doubts.count == 1)
        // An agreeing clock removes the doubt; a disagreeing clock decides, with a doubt.
        let agreeing = SideToMoveRule.decide(board: board, lastMove: move, runningClockAtTop: true, whiteAtBottom: true)
        #expect(agreeing == .init(side: .black, source: .lastMoveHighlight, doubts: []))
        let disagreeing = SideToMoveRule.decide(board: board, lastMove: move, runningClockAtTop: false, whiteAtBottom: true)
        #expect(disagreeing.side == .white && disagreeing.source == .runningClock && disagreeing.doubts.count == 1)
    }

    /// With neither a highlight nor a clock nothing on the board says whose turn it is, so the
    /// bottom player is offered with a doubt rather than returned as a confident reading.
    @Test func anAssumedSideToMoveIsDoubted() {
        let decision = SideToMoveRule.decide(board: board, lastMove: nil, runningClockAtTop: nil, whiteAtBottom: true)
        #expect(decision.side == .white && decision.source == .bottomPlayerDefault)
        #expect(decision.doubts.count == 1, "\(decision.doubts)")
        // No move has been played in the start position, so White to move is not an assumption:
        // it has its own source, so the app does not caption it "assumed: you are at the bottom"
        // for a player with the black pieces (Black is at the bottom here).
        let start = SideToMoveRule.decide(board: Position.start.board, lastMove: nil, runningClockAtTop: nil, whiteAtBottom: false)
        #expect(start.side == .white && start.source == .startPosition && start.doubts.isEmpty)
        // A king standing in check settles it: the opponent's move cannot have left its own king
        // attacked, so the player in check is to move. Black at the bottom, Black in check from b5.
        let check = pieces(fen: "rnbqkbnr/ppp2ppp/8/1B1pp3/4P3/8/PPPP1PPP/RNBQK1NR")
        let confirmed = SideToMoveRule.decide(board: check, lastMove: nil, runningClockAtTop: nil, whiteAtBottom: false)
        #expect(confirmed == .init(side: .black, source: .checkRule, doubts: []))
        // The same board with White at the bottom: the rule flips the assumption, as before.
        let flipped = SideToMoveRule.decide(board: check, lastMove: nil, runningClockAtTop: nil, whiteAtBottom: true)
        #expect(flipped == .init(side: .black, source: .checkRule, doubts: []))
    }

    /// Squares a user marked by hand can form a pair that reads as a legal move. Only playing the
    /// move backward separates them: the position before the real move must be one where the
    /// opponent was not already in check.
    @Test func aMarkedPairLosesToTheMoveThatCanHaveHappened() throws {
        // A yellow-green pair on b2 and b4 (the pawn's double step, giving check to the king on
        // a5) next to a red-orange marked pair on c4 and d5, with the marks tinted more strongly.
        let board = pieces(fen: "r7/3q4/1b1p4/k7/pPQP1P2/8/P5PP/1KR4R")
        let tinted = [sq("c4"), sq("d5"), sq("b4"), sq("b2")]
        let apart = 0.55, together = 0.01
        let distances: [[Double]] = [[0, together, apart, apart], [together, 0, apart, apart],
                                     [apart, apart, 0, together], [apart, apart, together, 0]]
        let resolution = try #require(LastMoveResolver.resolve(tinted: tinted, tintDistances: distances,
                                                               board: board, bottomColor: .white))
        #expect(resolution.from == sq("b2") && resolution.to == sq("b4") && resolution.mover == .white)
        // Read d5-c4 instead, the pawn would already have stood on b4 with the black king in
        // check and White to move.
        let marked = LastMoveResolver.Resolution(from: sq("d5"), to: sq("c4"), mover: .white, highlighted: [sq("d5"), sq("c4")])
        #expect(!LastMoveResolver.predecessorIsPossible(marked, board: board))
        let played = LastMoveResolver.Resolution(from: sq("b2"), to: sq("b4"), mover: .white, highlighted: [sq("b2"), sq("b4")])
        #expect(LastMoveResolver.predecessorIsPossible(played, board: board))
        // With nothing else tinted, the marked pair is still read: a board whose pieces were
        // misread must not lose its last move to this test.
        let alone = try #require(LastMoveResolver.resolve(tinted: [sq("c4"), sq("d5")], board: board, bottomColor: .white))
        #expect(alone.from == sq("d5") && alone.to == sq("c4"))
    }

    /// A reviewed game draws the move's own two squares in the classification color instead of the
    /// last-move yellow: a red blunder, a salmon mistake, a teal brilliancy, a green best move.
    /// No hue is assumed anywhere, and none of these is the saturated red of a premove, so all
    /// four still read as the last move.
    @Test func reviewClassificationColorsReadAsTheLastMove() {
        let board = pieces(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")
        let e2 = 52, e4 = 36   // display cells of the two squares, White at the bottom
        for (name, tint) in [("blunder red", RGB(250, 65, 45)), ("mistake salmon", RGB(255, 119, 105)),
                             ("brilliant teal", RGB(38, 194, 163)), ("best green", RGB(129, 182, 76))] {
            var colors = (0..<64).map { ($0 / 8 + $0 % 8) % 2 == 0 ? SyntheticBoard.greenLight : SyntheticBoard.greenDark }
            for cell in [e2, e4] { colors[cell] = colors[cell] * 0.45 + tint * 0.55 }
            let detection = BoardDetection(originX: 0, originY: 0, cellSize: 100, score: 0.9,
                                           lightColor: SyntheticBoard.greenLight, darkColor: SyntheticBoard.greenDark,
                                           cellColors: colors)
            let analysis = HighlightDetector.analyze(detection)
            #expect(Set(analysis.tinted) == [e2, e4], "\(name): \(analysis.tinted)")
            // A blunder's red is in the same family as a premove's, so the family alone decides
            // nothing: with no other tint on the board there is no premove group.
            #expect(LastMoveResolver.premoveGroup([0, 1], estimates: analysis.tintEstimates, distance: { _, _ in 0 }).isEmpty,
                    "\(name): read as a premove")
            let squares = analysis.tinted.map { DisplayGrid.square(row: $0 / 8, column: $0 % 8, whiteAtBottom: true) }
            let resolution = LastMoveResolver.resolve(tinted: squares, tintDistances: analysis.tintDistances,
                                                      board: board, estimates: analysis.tintEstimates, bottomColor: .white)
            #expect(resolution?.from == sq("e2") && resolution?.to == sq("e4"), "\(name): \(String(describing: resolution))")
        }
    }

    /// The piece a move captured is not on the board any more, so a check along a line that runs
    /// through the square it stood on says nothing: it would have blocked that line.
    @Test func aCaptureOnTheDestinationIsAllowedToHaveBlockedTheLine() {
        // White knight on a4, white rook on a1, black king on a8: undoing c3-a4 opens the a-file,
        // but the piece the knight took on a4 stood in the way.
        let board = pieces(fen: "k7/8/8/8/N7/8/8/R3K3")
        let capture = LastMoveResolver.Resolution(from: sq("c3"), to: sq("a4"), mover: .white, highlighted: [sq("c3"), sq("a4")])
        #expect(LastMoveResolver.predecessorIsPossible(capture, board: board))
        // The same rook, a knight that landed off the line: nothing could have blocked it.
        let aside = pieces(fen: "k7/8/8/1N6/8/8/8/R3K3")
        let elsewhere = LastMoveResolver.Resolution(from: sq("c3"), to: sq("b5"), mover: .white, highlighted: [sq("c3"), sq("b5")])
        #expect(!LastMoveResolver.predecessorIsPossible(elsewhere, board: aside))
    }

    /// Castling puts the rook back too, and a promotion is tried both as the piece shown and as
    /// the pawn it came from.
    @Test func castlingAndPromotionAreUndoneCorrectly() {
        let castled = pieces(fen: "r3k2r/8/8/8/8/8/8/R4RK1")
        let castling = LastMoveResolver.Resolution(from: sq("e1"), to: sq("g1"), mover: .white,
                                                   highlighted: [sq("e1"), sq("h1")])
        #expect(LastMoveResolver.predecessorIsPossible(castling, board: castled))
        let undone = LastMoveResolver.predecessors(castling, board: castled)
        #expect(undone.count == 1 && undone[0].captured == nil)
        #expect(undone[0].board[sq("e1").index] == Piece(color: .white, kind: .king))
        #expect(undone[0].board[sq("h1").index] == Piece(color: .white, kind: .rook))
        #expect(undone[0].board[sq("f1").index] == nil && undone[0].board[sq("g1").index] == nil)
        // A queen on the last rank: both "the queen came from b7" and "a pawn promoted there".
        let promoted = pieces(fen: "1Q6/8/8/8/8/8/8/K5k1")
        let promotion = LastMoveResolver.Resolution(from: sq("b7"), to: sq("b8"), mover: .white,
                                                    highlighted: [sq("b7"), sq("b8")])
        let both = LastMoveResolver.predecessors(promotion, board: promoted)
        #expect(both.count == 2)
        #expect(both[0].board[sq("b7").index] == Piece(color: .white, kind: .queen))
        #expect(both[1].board[sq("b7").index] == Piece(color: .white, kind: .pawn))
    }

    @Test func startPositionAndCheckRuleOverrideTheClock() {
        let start = SideToMoveRule.decide(board: Position.start.board, lastMove: nil, runningClockAtTop: false, whiteAtBottom: false)
        #expect(start.side == .white && start.source == .startPosition)
        let startAgreeing = SideToMoveRule.decide(board: Position.start.board, lastMove: nil, runningClockAtTop: false, whiteAtBottom: true)
        #expect(startAgreeing.side == .white && startAgreeing.source == .runningClock)
        // Black is in check from the bishop on b5, whatever the clock says.
        let check = pieces(fen: "rnbqkbnr/ppp2ppp/8/1B1pp3/4P3/8/PPPP1PPP/RNBQK1NR")
        let decision = SideToMoveRule.decide(board: check, lastMove: nil, runningClockAtTop: true, whiteAtBottom: false)
        #expect(decision == .init(side: .black, source: .checkRule, doubts: []))
    }

    /// real_113: White's premove Ra1-h1 (red, rook still on a1) next to Black's last move
    /// Ke4-f4 (yellow). Read without the premove rule, "rook h1-a1" wins and flips the side.
    @Test func premovePairIsNotTheLastMove() throws {
        let red = RGB(255, -1, 1), yellow = RGB(250, 250, 50)
        let board = pieces(fen: "8/8/1K6/8/5k2/8/8/R7")
        let tinted = [sq("h1"), sq("a1"), sq("e4"), sq("f4")]
        let distances: [[Double]] = [[0, 0.004, 0.52, 0.46], [0.004, 0, 0.46, 0.5], [0.52, 0.46, 0, 0.004], [0.46, 0.5, 0.004, 0]]
        let resolution = try #require(LastMoveResolver.resolve(tinted: tinted, tintDistances: distances, board: board,
                                                               estimates: [red, red, yellow, yellow], bottomColor: .white))
        #expect(resolution.from == sq("e4") && resolution.to == sq("f4") && resolution.mover == .black)
        // real_090: the premove's red covers the last move's to-square b4 (Black played b5-b4,
        // then premoved b4-b3), so only one square of the move's own color is left and the move
        // has to be read across the two colors.
        let pawn = pieces(fen: "8/8/8/8/1p6/3K1Q2/7P/4k3")
        let second = try #require(LastMoveResolver.resolve(
            tinted: [sq("b3"), sq("b4"), sq("b5")], tintDistances: [[0, 0.12, 0.58], [0.12, 0, 0.56], [0.58, 0.56, 0]],
            board: pawn, estimates: [red, red, yellow], bottomColor: .black))
        #expect(second.from == sq("b5") && second.to == sq("b4"))
        // The red family is the whole family: the premove red measured on real screenshots and
        // Game Review's blunder and mistake reds all belong to it, because a premove square whose
        // tint blends with the last move's reaches no further than they do.
        #expect(HighlightDetector.isRedTint(RGB(255, -1, 1)) && HighlightDetector.isRedTint(RGB(238, -1, 7)))
        #expect(HighlightDetector.isRedTint(RGB(225, 75, 53)) && HighlightDetector.isRedTint(RGB(282, 96, 56)))
        // The last move's own yellows, ambers and an orange tint on a metal board stay out.
        #expect(!HighlightDetector.isRedTint(RGB(255, 255, 51)) && !HighlightDetector.isRedTint(RGB(247, 198, 49)))
        #expect(!HighlightDetector.isRedTint(RGB(236, 111, 25)))
    }

    /// premove_00112: a reviewed game where the last move is drawn in a mistake's salmon and the
    /// premove in its own red. Everything tinted is red, so only the more saturated red is the
    /// premove.
    @Test func theMoreSaturatedRedIsThePremove() throws {
        // Black's rook moved h7-h1 (salmon) while a knight on a3 is premoved a3-c4 (red).
        let board = pieces(fen: "6k1/8/8/8/8/n7/8/K6r")
        // Strength order: the premove's two squares first (a3, c4), then the move's (h1, h7).
        let tinted = [sq("a3"), sq("c4"), sq("h1"), sq("h7")]
        let near = 0.003, far = 0.245
        let distances: [[Double]] = [[0, near, far, far], [near, 0, far, far],
                                     [far, far, 0, near], [far, far, near, 0]]
        let premoveRed = RGB(251, 6, -5), salmon = RGB(255, 88, 71)
        let estimates = [premoveRed, premoveRed, salmon, salmon]
        let group = LastMoveResolver.premoveGroup([0, 1, 2, 3], estimates: estimates,
                                                  distance: { distances[$0][$1] })
        #expect(group == [0, 1])
        let resolution = try #require(LastMoveResolver.resolve(tinted: tinted, tintDistances: distances, board: board,
                                                               estimates: estimates, bottomColor: .white))
        #expect(resolution.from == sq("h7") && resolution.to == sq("h1"))
    }

    /// premove_00116: the premove's red pair beside the move's own complete pair. A square of each
    /// color also reads as a move, and its two tints sit exactly on the cross-tint threshold, so
    /// only the premove rule keeps it from winning on tint strength.
    @Test func aMixedPairLosesWhileTheMovesOwnPairIsComplete() throws {
        // White's king moved e1-d1 (amber) and White premoved Rc2-e2 (red, the rook still on c2).
        // "The king came from e2" reads as a move too, and its two tints sit exactly on the
        // cross-tint threshold, so it pays nothing for them and wins on tint strength alone.
        let board = pieces(fen: "7k/8/8/8/8/8/2R5/3K4")
        let tinted = [sq("e2"), sq("c2"), sq("d1"), sq("e1")]
        let d = 0.3
        let distances: [[Double]] = [[0, 0, d, d], [0, 0, d, d], [d, d, 0, 0], [d, d, 0, 0]]
        let red = RGB(255, 6, -5), amber = RGB(247, 198, 49)
        let resolution = try #require(LastMoveResolver.resolve(
            tinted: tinted, tintDistances: distances, board: board,
            estimates: [red, red, amber, amber], bottomColor: .white))
        #expect(resolution.from == sq("e1") && resolution.to == sq("d1"))
        // Without the premove's red to explain them, the strongest pair wins and the rook is read
        // as the piece that moved.
        let plain = try #require(LastMoveResolver.resolve(
            tinted: tinted, tintDistances: distances, board: board,
            estimates: [amber, amber, amber, amber], bottomColor: .white))
        #expect(plain.from == sq("e2") && plain.to == sq("c2"))
    }

    /// uni3k synth_00224: White played Rd6-d2 and Black has selected the c5 pawn. "Pawn d6xc5
    /// by Black" scores the same, and only the tint order broke the tie. The player at the
    /// bottom (Black) is the one selecting, so the move was White's.
    @Test func selectionTieFavorsTheTopPlayersMove() throws {
        let board = pieces(fen: "2b5/7p/8/2p5/1r6/2k1q1n1/2pR4/2KR4")
        let tinted = [sq("c5"), sq("d2"), sq("d6")]
        let resolution = try #require(LastMoveResolver.resolve(tinted: tinted, board: board, bottomColor: .black))
        #expect(resolution.from == sq("d6") && resolution.to == sq("d2") && resolution.mover == .white)
        #expect(resolution.selected == sq("c5"))
    }

    @Test func implausibleReadingIsMarked() throws {
        // Only a knight on g1 and an empty e8 are tinted: "knight e8-g1" cannot be a move.
        let board = pieces(fen: "rnbq1bnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR")
        let resolution = try #require(LastMoveResolver.resolve(tinted: [sq("e8"), sq("g1")], board: board))
        #expect(!resolution.isPlausible)
        let plausible = try #require(LastMoveResolver.resolve(tinted: [sq("e2"), sq("e4")], board: pieces(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR")))
        #expect(plausible.isPlausible)
    }

    /// stress synth_00112: a black rook that just moved h6-h8 has no castling right.
    @Test func lastMoveRemovesCastlingRights() {
        let board = pieces(fen: "rn1qkb1r/ppp5/4npp1/3pP3/N1P4p/7P/PP1PQKP1/R1B2B1R")
        let position = PositionAssembler.position(pieces: board, sideToMove: .white, lastMove: (sq("h6"), sq("h8")))
        #expect(position.castlingRights.fen == "q")
        let king = pieces(fen: "r3k2r/8/8/8/8/8/8/R3K2R")
        #expect(PositionAssembler.position(pieces: king, sideToMove: .black, lastMove: (sq("e2"), sq("e1"))).castlingRights.fen == "kq")
        // Castling is reported as the king's move and removes nothing more than the board does.
        let castled = pieces(fen: "r3k2r/8/8/8/8/8/8/R4RK1")
        #expect(PositionAssembler.position(pieces: castled, sideToMove: .black, lastMove: (sq("e1"), sq("g1"))).castlingRights.fen == "kq")
    }

    /// cut_top boards: cells above the image have no color (the detector stores black); they must
    /// not count as tints or pull down their neighbors' base colors.
    @Test func unmeasuredCellsAreNeverTinted() {
        let cell = 100.0
        let image = SyntheticBoard.render(width: 900, height: 750, board: CGRect(x: 50, y: -100, width: 800, height: 800),
                                          tintedCells: [52, 36])
        var colors = (0..<64).map { ($0 / 8 + $0 % 8) % 2 == 0 ? SyntheticBoard.greenLight : SyntheticBoard.greenDark }
        for i in 0..<8 { colors[i] = RGB(0, 0, 0) }
        let yellow = SyntheticBoard.highlight
        colors[52] = colors[52] * 0.5 + yellow * 0.5
        colors[36] = colors[36] * 0.5 + yellow * 0.5
        let detection = BoardDetection(originX: 50, originY: -100, cellSize: cell, score: 0.9, lightColor: SyntheticBoard.greenLight,
                                       darkColor: SyntheticBoard.greenDark, cellColors: colors)
        let analysis = HighlightDetector.analyze(detection, image: image)
        #expect(analysis.measured.prefix(8).allSatisfy { !$0 } && analysis.measured.dropFirst(8).allSatisfy { $0 })
        #expect(Set(analysis.tinted) == [52, 36], "\(analysis.tinted)")
    }

    /// A faint partner of a clear tint (a blue tint on the icy sea board): the weaker square of the
    /// same tint color is taken.
    @Test func faintPartnerOfAClearTintIsFound() {
        // A 50% blue tint on a light square and on a bluish dark square close to the tint color.
        let blue = RGB(92, 139, 176)
        let light = RGB(hex: 0xD9E4E8), dark = blue + RGB(20, 12, 4)
        var colors = (0..<64).map { ($0 / 8 + $0 % 8) % 2 == 0 ? light : dark }
        var state: UInt64 = 7
        for i in 0..<64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let noise = Double(state >> 33) / Double(1 << 31) - 0.5
            colors[i] = colors[i] + RGB(noise * 8, noise * 6, noise * 5)
        }
        colors[20] = colors[20] * 0.5 + blue * 0.5
        colors[28] = colors[28] * 0.5 + blue * 0.5
        let detection = BoardDetection(originX: 0, originY: 0, cellSize: 100, score: 0.9, lightColor: light, darkColor: dark,
                                       cellColors: colors)
        let analysis = HighlightDetector.analyze(detection)
        #expect(analysis.cells[28].strength < 1, "the partner alone would pass: \(analysis.cells[28].strength)")
        #expect(analysis.tinted == [20, 28])
    }
}
