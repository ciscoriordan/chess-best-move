import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

// The definitions behind the project's headline numbers: what counts as correct, what counts as
// silently wrong, and what every rate is divided by. These are the numbers the gate and the README
// quote, so the rules are tested here and not only exercised by running the tool.

@Suite("Eval scoring rules")
struct EvalScoringTests {
    static let start = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR"
    /// The position after 1.e4, whose last move e2-e4 the drawn tints on e2 and e4 explain.
    static let afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR"
    /// A quiet position that is not the start position, so the side to move does not follow from
    /// the rules of chess.
    static let endgame = "8/8/4k3/8/8/4K3/4P3/8"

    @Test func aCorrectReadingWithoutADoubtIsNeitherSilentNorFlagged() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!])
        let result = try EvalFixture.score(label, tinted: EvalFixture.cells(["e2", "e4"]))
        #expect(result.detected)
        #expect(result.lowConfidence.isEmpty, "\(result.lowConfidence)")
        #expect(result.placementExact)
        #expect(result.lastMoveCorrect)
        #expect(result.highlightCorrect == true)
        #expect(result.positionCorrect)
        #expect(result.readingCorrect)
        #expect(!result.silentlyWrong)
        #expect(!result.flaggedButCorrect)
    }

    /// The reading that sent the holdout's one real silent failure through as a pass: the position
    /// is right, the last move is not, and nothing was flagged. The last move sets the en passant
    /// square and subtracts castling rights, so this is a wrong answer, not a cosmetic one.
    @Test func aWrongLastMoveWithoutADoubtIsSilentlyWrong() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "d2d4"),
                                          highlighted: [Square("d2")!, Square("d4")!])
        let result = try EvalFixture.score(label, tinted: EvalFixture.cells(["e2", "e4"]))
        #expect(result.lowConfidence.isEmpty, "\(result.lowConfidence)")
        #expect(result.positionCorrect, "the placement, orientation and side to move are all right")
        #expect(!result.lastMoveCorrect)
        #expect(!result.readingCorrect)
        #expect(result.silentlyWrong)
        #expect(result.silentCauses?.contains("lastMove") == true, "\(result.silentCauses ?? [])")
    }

    @Test func aWrongHighlightSetWithoutADoubtIsSilentlyWrong() throws {
        // The label lists three tinted squares (a selection besides the move); only two are drawn.
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!, Square("a7")!])
        let result = try EvalFixture.score(label, tinted: EvalFixture.cells(["e2", "e4"]))
        #expect(result.lowConfidence.isEmpty, "\(result.lowConfidence)")
        #expect(result.lastMoveCorrect)
        #expect(result.highlightCorrect == false)
        #expect(!result.readingCorrect)
        #expect(result.silentlyWrong)
        #expect(result.silentCauses?.contains("highlights") == true, "\(result.silentCauses ?? [])")
    }

    @Test func aLastMoveInventedWhereTheLabelHasNoneIsSilentlyWrong() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: nil, highlighted: [])
        let result = try EvalFixture.score(label, tinted: EvalFixture.cells(["e2", "e4"]))
        #expect(result.lowConfidence.isEmpty, "\(result.lowConfidence)")
        #expect(!result.lastMoveCorrect)
        #expect(result.silentlyWrong)
    }

    @Test func theInitialPositionSettlesTheSideToMoveWithoutALabel() throws {
        let label = try EvalFixture.label(placement: Self.start, sideToMove: nil)
        let (side, source) = labeledSideToMove(label)
        #expect(side == .white, "only White can be to move in the initial position")
        #expect(source == "startPosition")
        let result = try EvalFixture.score(label)
        #expect(result.checkable)
        #expect(result.sideToMoveLabel == "w")
        #expect(result.sideToMoveLabelSource == "startPosition")
        #expect(result.sideToMoveCorrect == true)
        #expect(result.positionCorrect)
        #expect(!result.silentlyWrong)
    }

    @Test func theInitialPositionRuleNeedsAQuietLabel() throws {
        // A last move means the game is under way: the position on the board is not the start.
        let moved = try EvalFixture.label(placement: Self.start, sideToMove: nil, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!])
        #expect(labeledSideToMove(moved).side == nil)
        // A square nobody can read means the placement is not known to be the start position.
        let unknown = try EvalFixture.label(placement: "?nbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR", sideToMove: nil)
        #expect(labeledSideToMove(unknown).side == nil)
        let other = try EvalFixture.label(placement: Self.endgame, sideToMove: nil)
        #expect(labeledSideToMove(other).side == nil)
    }

    /// A label that says "unknown" is not a label that says "right". An answer nobody can check,
    /// given without a doubt, is exactly the case the app must route to Check position.
    @Test func anUnverifiableSideToMoveNeverCountsAsCorrect() throws {
        let label = try EvalFixture.label(placement: Self.endgame, sideToMove: nil)
        let result = try EvalFixture.score(label)
        #expect(result.determinate)
        #expect(!result.checkable)
        #expect(result.sideToMoveLabel == nil)
        #expect(result.sideToMoveCorrect == nil)
        #expect(!result.positionCorrect, "an unknown side to move must not pass as a correct position")
        #expect(!result.readingCorrect)
        if result.lowConfidence.isEmpty {
            #expect(result.silentlyWrong)
            #expect(result.silentCauses?.contains("sideToMove.unverified") == true, "\(result.silentCauses ?? [])")
        } else {
            #expect(!result.silentlyWrong, "a doubt was raised, so the app asks before analyzing")
            #expect(!result.flaggedButCorrect, "an unverifiable reading is never counted as correct")
        }
    }

    @Test func anUnknownSquareIsNotACorrectPosition() throws {
        let label = try EvalFixture.label(placement: "?nbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR")
        let result = try EvalFixture.score(label)
        #expect(!result.checkable)
        #expect(!result.positionCorrect)
        #expect(result.hiddenSquares == ["a8"])
    }

    @Test func aScreenWithSeveralBoardsIsNotScoredFieldByField() throws {
        let label = try EvalFixture.label(placement: Self.start, expectsRefusal: true)
        let result = try EvalFixture.score(label)
        #expect(!result.determinate, "the label describes one of several boards, so its fields prove nothing")
        #expect(!result.checkable)
        #expect(!result.positionCorrect)
        if result.lowConfidence.isEmpty {
            #expect(result.silentlyWrong)
            #expect(result.silentCauses?.contains("ambiguousBoards") == true, "\(result.silentCauses ?? [])")
        }
    }

    /// The castling and en passant fields are compared wherever the label has a FEN, so a wrong
    /// position counts as a wrong castling field instead of leaving the comparison.
    @Test func theFENFieldsAreComparedEvenWhenTheReadingIsWrong() throws {
        let fen = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"
        let label = try EvalFixture.label(placement: Self.start, fen: fen)
        // The model drops the h1 rook: the position is wrong and White's king-side right goes with it.
        let result = try EvalFixture.score(label, reads: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBN1")
        #expect(!result.placementExact)
        #expect(result.castlingCorrect == false, "the comparison must still happen")
        #expect(result.fenOnCorrectPosition == false)
        #expect(result.castlingLabel == "KQkq")
    }
}

@Suite("Eval summaries")
struct EvalSummaryTests {
    /// Denominators come from the labels, never from the outcome: the same set of labels read
    /// worse must lower a numerator and leave every denominator where it was.
    @Test func denominatorsDoNotMoveWhenTheRecognizerGetsWorse() {
        func results(wrong: Int) -> [ImageResult] {
            (0..<10).map { i in
                evalResult(file: "\(i).png", placementExact: i >= wrong, castlingCorrect: i >= wrong,
                           enPassantCorrect: true, fenOnCorrectPosition: i >= wrong)
            }
        }
        let good = summarize("set", results(wrong: 0), excludedLabels: 0)
        let bad = summarize("set", results(wrong: 4), excludedLabels: 0)
        #expect(good.images == bad.images)
        #expect(good.determinateImages == bad.determinateImages)
        #expect(good.checkableImages == bad.checkableImages)
        #expect(good.fenLabeled == bad.fenLabeled)
        #expect(good.placementExactRate == 1 && bad.placementExactRate == 0.6)
        #expect(good.positionCorrectRate == 1 && bad.positionCorrectRate == 0.6)
        #expect(good.castlingAccuracy == 1 && bad.castlingAccuracy == 0.6)
        // The informational "on correct positions" figure is the one that shrinks, and it says so.
        #expect(good.fenComparedOnCorrectPositions == 10 && bad.fenComparedOnCorrectPositions == 6)
    }

    /// Refusing an image does not take its labeled FEN out of the comparison, or a recognizer that
    /// gives up more often would report better castling rights.
    @Test func anUndetectedImageStaysInTheFENDenominator() throws {
        let label = try EvalFixture.label(placement: EvalScoringTests.start,
                                          fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1")
        let missing = missingResult(label, loaded: true, hidden: [], milliseconds: 0, failures: ["recognition error"])
        #expect(missing.castlingCorrect == false)
        #expect(missing.castlingLabel == "KQkq")
        #expect(missing.fenOnCorrectPosition == false)
        let summary = summarize("set", [missing, evalResult(castlingCorrect: true, enPassantCorrect: true,
                                                            fenOnCorrectPosition: true)], excludedLabels: 0)
        #expect(summary.fenLabeled == 2)
        #expect(summary.castlingAccuracy == 0.5)
        #expect(summary.fenComparedOnCorrectPositions == 1)
    }

    @Test func illegalCastlesAreARateOverALabelDeterminedDenominator() {
        let results = (0..<10).map { i in
            evalResult(file: "\(i).png", placementExact: i >= 4, castlingCorrect: true, enPassantCorrect: true,
                       illegalCastles: i == 0 ? ["e1g1"] : [], fenOnCorrectPosition: i >= 4)
        }
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.fenLabeled == 10)
        #expect(summary.illegalCastleAvailable == 1)
        #expect(summary.illegalCastleAvailableRate == 0.1)
    }

    @Test func severalBoardScreensAreOutOfTheFieldRatesAndScoredOnTheirOwn() {
        var results = (0..<6).map { evalResult(file: "\($0).png") }
        // Two ambiguous screens: one refused, one answered with a doubt, one answered flatly.
        results.append(evalResult(file: "a.png", detected: false, expectsRefusal: true))
        results.append(evalResult(file: "b.png", placementExact: false, expectsRefusal: true, lowConfidence: ["several boards"]))
        results.append(evalResult(file: "c.png", placementExact: false, expectsRefusal: true))
        let summary = summarize("multiboard", results, excludedLabels: 0)
        #expect(summary.images == 9)
        #expect(summary.determinateImages == 6, "the ambiguous screens have no determinate truth")
        #expect(summary.placementExactRate == 1, "a lucky or unlucky thumbnail must not move the placement rate")
        #expect(summary.positionCorrectRate == 1)
        #expect(summary.ambiguousImages == 3)
        #expect(summary.ambiguousHandled == 2)
        #expect(summary.ambiguousHandledRate == 2.0 / 3.0)
        #expect(summary.silentlyWrong == 1, "the one answered flatly")
        #expect(summary.silentlyWrongByCause["ambiguousBoards"] == 1)
        #expect(summary.flaggedAndUncheckable == 1)
        #expect(summary.flaggedAndWrong == 0)
    }

    @Test func hiddenSquaresAreCountedOnEveryImageIncludingTheRefusedOnes() {
        let results = [
            evalResult(file: "0.png", hiddenSquares: ["a1"]),
            evalResult(file: "1.png", hiddenSquares: ["a1"], lowConfidence: ["covered squares"]),
            evalResult(file: "2.png", detected: false, hiddenSquares: ["a1", "a2"]),
            evalResult(file: "3.png"),
        ]
        let summary = summarize("covered", results, excludedLabels: 0)
        #expect(summary.hiddenSquareImages == 3, "refusing an unreadable image must not take it out of the count")
        #expect(summary.hiddenSquaresWithoutDoubt == 1)
        #expect(summary.hiddenSquaresNotDetected == 1)
    }

    @Test func aRefusedImageIsNotSilentlyWrongButStillCountsInTheRate() {
        let results = [
            evalResult(file: "0.png", detected: false),
            evalResult(file: "1.png", placementExact: false),
            evalResult(file: "2.png"),
            evalResult(file: "3.png"),
        ]
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.notDetected == 1)
        #expect(summary.silentlyWrong == 1)
        #expect(summary.silentlyWrongRate == 0.25, "the rate is over every image of the set")
        #expect(summary.positionCorrectRate == 0.5, "the refused image is still a label the recognizer did not read")
    }

    @Test func flaggedButCorrectNeedsTheWholeReadingToBeRight() {
        let results = [
            evalResult(file: "0.png", lowConfidence: ["doubt"]),
            evalResult(file: "1.png", lastMoveCorrect: false, lowConfidence: ["doubt"]),
            evalResult(file: "2.png", unknownSquares: ["a1"], lowConfidence: ["doubt"]),
        ]
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.flaggedButCorrect == 1)
        #expect(summary.flaggedAndWrong == 1)
        #expect(summary.flaggedAndUncheckable == 1)
        #expect(summary.lowConfidenceRate == 1)
    }

    /// What the over-flagging limit is measured on. A correct reading that used to carry no doubt
    /// and starts carrying one costs one confidently correct image; a board that used to be read
    /// wrong and is now read correctly, still with a doubt, costs nothing, although it adds one to
    /// `flaggedButCorrect`. That difference is why the gate's limit is this floor and not a
    /// ceiling on the flagged-but-correct count.
    @Test func confidentlyCorrectCountsTheReadingsNobodyHasToConfirm() {
        let before = [
            evalResult(file: "0.png"),
            evalResult(file: "1.png"),
            evalResult(file: "2.png", lastMoveCorrect: false, lowConfidence: ["squares too small"]),
        ]
        let summary = summarize("set", before, excludedLabels: 0)
        #expect(summary.confidentlyCorrect == 2)
        #expect(summary.confidentlyCorrectRate == 2.0 / 3.0)
        #expect(summary.flaggedButCorrect == 0)

        // The third image is now read correctly, and is still doubted.
        let improved = [before[0], before[1], evalResult(file: "2.png", lowConfidence: ["squares too small"])]
        let better = summarize("set", improved, excludedLabels: 0)
        #expect(better.confidentlyCorrect == 2, "a reading gained while still flagged does not move the floor")
        #expect(better.flaggedButCorrect == 1, "while the flagged-but-correct count rises by that same image")

        // The first image is read as before, and now carries a doubt.
        let doubted = [evalResult(file: "0.png", lowConfidence: ["board art"]), before[1], before[2]]
        let worse = summarize("set", doubted, excludedLabels: 0)
        #expect(worse.confidentlyCorrect == 1, "a reading that used to need no confirmation now does")
    }

    @Test func theSideToMoveRateCountsDerivedAndUnverifiableLabels() {
        let results = [
            evalResult(file: "0.png"),
            evalResult(file: "1.png", sideToMoveLabel: "w", sideToMoveLabelSource: "startPosition"),
            evalResult(file: "2.png", sideToMoveLabel: "b", sideToMoveLabelSource: "startPosition",
                       sideToMoveCorrect: false),
            evalResult(file: "3.png", sideToMoveLabel: nil, sideToMoveLabelSource: nil),
        ]
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.sideToMoveLabeled == 3)
        #expect(summary.sideToMoveFromStartPosition == 2)
        #expect(summary.sideToMoveUnverified == 1)
        #expect(summary.sideToMoveAccuracy == 2.0 / 3.0)
        #expect(summary.checkableImages == 3)
        #expect(summary.silentlyWrong == 2, "the wrong side and the unverifiable one, both unflagged")
        #expect(summary.silentlyWrongByCause["sideToMove.unverified"] == 1)
    }
}

// Why a reading of the tinted squares came out wrong. Almost every result that is still silently
// wrong is a misread last move on an otherwise correct board, so the evaluation has to say which
// kind of mistake it was: a set name does not name the work, and "the premove pair was chosen",
// "the tint was never seen" and "a pair the rules reject was chosen" are three different jobs.

@Suite("Eval last-move causes")
struct EvalReadingCauseTests {
    /// A quiet middlegame: White has just played e2-e4, drawn as tints on e2 and e4.
    static let afterE4 = "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR"

    /// Scores the screen with `tinted` drawn on it and returns the cause the tool assigned.
    static func cause(_ label: LabeledImage, tinted: [String]) throws -> (lastMove: String?, highlight: String?) {
        let result = try EvalFixture.score(label, tinted: EvalFixture.cells(tinted))
        return (result.lastMoveCause, result.highlightCause)
    }

    @Test func aRightReadingHasNoCause() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!])
        let causes = try Self.cause(label, tinted: ["e2", "e4"])
        #expect(causes.lastMove == nil)
        #expect(causes.highlight == nil)
    }

    /// The largest bucket of the silent failures that are left: a red premove pair is drawn, the
    /// last-move tint is drawn too, and the premove pair is what comes back.
    @Test func thePremovePairIsNamedAsThePremove() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!], premove: ["b8", "c6"])
        let causes = try Self.cause(label, tinted: ["b8", "c6"])
        #expect(causes.lastMove == ReadingCause.premoveChosen, "\(causes)")
        #expect(causes.highlight == ReadingCause.premoveChosen, "\(causes)")
    }

    @Test func aSelectedSquarePairedWithTheMoveIsNamedAsTheSelection() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!], selected: "a7")
        let causes = try Self.cause(label, tinted: ["e2", "a7"])
        #expect(causes.lastMove == ReadingCause.selectionPaired, "\(causes)")
    }

    @Test func aBadgeSquareIsNamedAsTheBadge() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!],
                                          badges: ["e8"], resultTinted: ["e8"])
        let causes = try Self.cause(label, tinted: ["e2", "e8"])
        #expect(causes.lastMove == ReadingCause.badgeSquarePaired, "\(causes)")
    }

    @Test func aMarkOrAnArrowEndpointIsNamedAsAMarker() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!], marked: ["h7"])
        let causes = try Self.cause(label, tinted: ["e2", "h7"])
        #expect(causes.lastMove == ReadingCause.markerPaired, "\(causes)")
    }

    /// The second largest bucket: the tint is there and nothing else is drawn, and no move comes
    /// back. Nothing is tinted on the rendered screen, which is what a tint too faint to see
    /// looks like to the recognizer.
    @Test func aMissedTintWithNothingElseDrawnIsNamedAsFaint() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!], lastMoveTintOpacity: 0.36)
        let causes = try Self.cause(label, tinted: [])
        #expect(causes.lastMove == ReadingCause.faintTintMissed, "\(causes)")
    }

    /// The same miss on a board that also carries other tints is a different job: telling the
    /// move's pair from the others, not seeing it at all.
    @Test func aMissedTintOnABoardWithOtherTintsIsNamedSeparately() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!], hints: ["d5", "d6"])
        let causes = try Self.cause(label, tinted: [])
        #expect(causes.lastMove == ReadingCause.extraTintsHidMove, "\(causes)")
    }

    @Test func aPairReportedWhereNothingIsDrawnIsNamedAsSuch() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: nil, highlighted: [])
        let causes = try Self.cause(label, tinted: ["e2", "e4"])
        #expect(causes.lastMove == ReadingCause.noHighlightPresent, "\(causes)")
    }

    /// A pair the rules of chess reject on the very board the recognizer read: nothing arrived on
    /// h8 from e4, so this pair could have been thrown out without any tint measurement at all.
    @Test func aPairNoPieceCouldHavePlayedIsNamedAsRetrogradeIllegal() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!])
        // e5 is empty and h8 holds the black rook, so the pair reads as a move to h8 -- which no
        // rook could have made from e5.
        let causes = try Self.cause(label, tinted: ["e5", "h8"])
        #expect(causes.lastMove == ReadingCause.retrogradeIllegalPair, "\(causes)")
    }

    /// A board read upside down mirrors every square of the pair, so the pair is a consequence of
    /// the orientation and not a second mistake. The cause of a wrong reading is decided by
    /// `readingCause`, which is asked here directly so the orientation can be wrong on its own.
    @Test func aWrongOrientationIsNamedBeforeTheSquares() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!], premove: ["b8", "c6"])
        let board = try LabelLoader.parsePlacement(Self.afterE4, file: "test").board
        let mirrored = (from: Square("e7")!, to: Square("e5")!)
        let cause = readingCause(label: label, detected: true, orientationCorrect: false,
                                 reported: [mirrored.from, mirrored.to], drawn: [Square("e2")!, Square("e4")!],
                                 move: mirrored, board: board)
        #expect(cause == ReadingCause.orientationWrong)
        // With the orientation right, the same reported pair is named by what the label draws.
        let premove = readingCause(label: label, detected: true, orientationCorrect: true,
                                   reported: [Square("b8")!, Square("c6")!], drawn: [Square("e2")!, Square("e4")!],
                                   move: (from: Square("b8")!, to: Square("c6")!), board: board)
        #expect(premove == ReadingCause.premoveChosen)
    }

    @Test func anUndetectedImageIsNamedAsSuch() throws {
        let label = try EvalFixture.label(placement: Self.afterE4, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!])
        let missing = missingResult(label, loaded: true, hidden: [], milliseconds: 0, failures: ["no board"])
        #expect(missing.lastMoveCause == ReadingCause.noBoard)
        #expect(missing.highlightCause == ReadingCause.noBoard)
    }

    /// Every wrong last move gets exactly one cause, so the buckets can be added up and compared
    /// with the wrong count itself.
    @Test func theBucketsAddUpToTheWrongCount() {
        let results = [
            evalResult(file: "0.png"),
            evalResult(file: "1.png", lastMoveCorrect: false, lastMoveCause: ReadingCause.premoveChosen),
            evalResult(file: "2.png", lastMoveCorrect: false, lastMoveCause: ReadingCause.premoveChosen),
            evalResult(file: "3.png", lastMoveCorrect: false, lastMoveCause: ReadingCause.faintTintMissed),
            evalResult(file: "4.png", detected: false),
        ]
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.lastMoveWrong == 4)
        #expect(summary.lastMoveByCause.values.reduce(0, +) == summary.lastMoveWrong)
        #expect(summary.lastMoveByCause[ReadingCause.premoveChosen] == 2)
        #expect(summary.lastMoveByCause[ReadingCause.faintTintMissed] == 1)
        #expect(summary.lastMoveByCause[ReadingCause.noBoard] == 1)
        // Every name is a key even at zero, so a limit on a bucket does not vanish with it.
        #expect(summary.lastMoveByCause[ReadingCause.selectionPaired] == 0)
        #expect(Set(summary.lastMoveByCause.keys) == Set(ReadingCause.all))
    }

    /// The buckets a round aims at are the ones that go through unasked, which is a smaller set
    /// than every wrong last move.
    @Test func theSilentBucketsCountOnlyTheUnflaggedOnes() {
        let results = [
            evalResult(file: "0.png", lastMoveCorrect: false, lastMoveCause: ReadingCause.premoveChosen),
            evalResult(file: "1.png", lastMoveCorrect: false, lastMoveCause: ReadingCause.premoveChosen,
                       lowConfidence: ["doubt"]),
        ]
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.lastMoveByCause[ReadingCause.premoveChosen] == 2)
        #expect(summary.silentLastMoveByCause[ReadingCause.premoveChosen] == 1, "the flagged one is not silent")
        #expect(summary.silentLastMoveByCause.values.reduce(0, +) == 1)
    }
}

// The retrograde test the `retrogradeIllegalPair` bucket rests on. It is the evaluation's own, so
// that the metric judges the recognizer's choice instead of restating the recognizer's rule; these
// tests are what keeps it honest, because a check that rejects real moves would inflate the bucket.

@Suite("Eval retrograde test")
struct EvalRetrogradeTests {
    static func board(_ placement: String) throws -> [Piece?] {
        try LabelLoader.parsePlacement(placement, file: "test").board
    }

    static func couldHappen(_ placement: String, _ uci: String) throws -> Bool {
        let move = try #require(Move(uci: uci))
        return lastMoveCouldHaveHappened(from: move.from, to: move.to, board: try board(placement))
    }

    @Test func anOrdinaryMoveIsAccepted() throws {
        // After 1.e4: the pawn on e4 came from e2.
        #expect(try Self.couldHappen("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR", "e2e4"))
        // A knight on f3 came from g1.
        #expect(try Self.couldHappen("rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R", "g1f3"))
    }

    @Test func aCaptureIsAcceptedAlthoughTheTakenPieceIsGone() throws {
        // A white pawn on d5 that captured on d5 diagonally, from e4. The square it came to holds
        // the pawn and nothing records what stood there.
        #expect(try Self.couldHappen("rnbqkbnr/ppp1pppp/8/3P4/8/8/PPPP1PPP/RNBQKBNR", "e4d5"))
    }

    @Test func aPromotionIsAcceptedInEitherReading() throws {
        // A white queen on b8 with nothing on b7: either a pawn promoted or a queen moved there.
        #expect(try Self.couldHappen("rQ2kbnr/p1pppppp/8/8/8/8/PPPPPPPP/RNB1KBNR", "b7b8"))
    }

    @Test func castlingIsAcceptedAsTheKingsTwoSquareMove() throws {
        // White has castled king-side: king on g1, rook on f1, e1 and h1 empty.
        #expect(try Self.couldHappen("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQ1RK1", "e1g1"))
        // Queen-side: king on c1, rook on d1, and e1 empty because the king left it.
        #expect(try Self.couldHappen("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/2KR1BNR", "e1c1"))
    }

    @Test func aPairNoPieceCouldHavePlayedIsRejected() throws {
        // Nothing stands on h8 that could have come from e4, and a rook does not move like that.
        #expect(try !Self.couldHappen("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR", "e4h8"))
        // The destination is empty: nothing arrived there.
        #expect(try !Self.couldHappen("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR", "e2e3"))
        // The start square is occupied, so the piece cannot have left it.
        #expect(try !Self.couldHappen("rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR", "d2e4"))
        // The path is blocked: a rook on a3 could not have come from a1 through the pawn on a2.
        #expect(try !Self.couldHappen("rnbqkbnr/pppppppp/8/8/8/R7/PPPPPPPP/1NBQKBNR", "a1a3"))
    }

    /// Legality, not only geometry: the move generator is asked, so a pin rules a pair out
    /// without a special case here.
    @Test func aMoveThatWouldHaveLeftTheMoversOwnKingInCheckIsRejected() throws {
        // The white king on e1 faces a black rook on e8 down the open file, with a white bishop
        // on e2 in the way. The bishop cannot have arrived on e2 from d1: while it stood on d1
        // the file was open and the king was in check, so it was Black's move, not White's.
        #expect(try !Self.couldHappen("4r3/8/8/8/8/8/4B3/3K4", "d1e2"))
        // The same bishop arriving from e3 along the file is fine: it never left the file, so the
        // king was never exposed.
        #expect(try Self.couldHappen("4r3/8/8/8/8/8/4R3/4K3", "e3e2"))
    }
}

// What a wrong last move costs. The last move is not a caption: it sets the en passant square and
// subtracts the castling rights the move proves lost, so a wrong one can change the position the
// engine is given. These numbers say how often it actually does.

@Suite("Eval last-move cost")
struct EvalLastMoveCostTests {
    /// The labeled last move is White's double pawn push e2-e4, and a black pawn on d4 can take
    /// it en passant, so reading the move right or wrong decides whether the engine is given the
    /// e3 square. The recognizer reads the tinted pair d5-d4 instead, which offers nothing.
    @Test func aWrongLastMoveThatMovesTheEnPassantSquareIsReported() throws {
        let position = "rnbqkbnr/pppp1ppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR"
        let label = try EvalFixture.label(placement: position, sideToMove: .black, lastMove: Move(uci: "e2e4"),
                                          highlighted: [Square("e2")!, Square("e4")!])
        let result = try EvalFixture.score(label, tinted: EvalFixture.cells(["d5", "d4"]))
        #expect(!result.lastMoveCorrect)
        #expect(result.enPassantFromLabeledMove == "e3", "the labeled push offers e3")
        #expect(result.enPassantFromReportedMove == "-")
        #expect(result.failures.contains { $0.contains("changes the FEN") }, "\(result.failures)")
    }

    @Test func aWrongLastMoveThatChangesNeitherFieldIsReportedAsSuch() throws {
        let quiet = "rnbqkbnr/pppppppp/8/8/8/5N2/PPPPPPPP/RNBQKB1R"
        let label = try EvalFixture.label(placement: quiet, sideToMove: .black, lastMove: Move(uci: "g1f3"),
                                          highlighted: [Square("g1")!, Square("f3")!])
        let result = try EvalFixture.score(label, tinted: EvalFixture.cells(["f3", "h1"]))
        #expect(!result.lastMoveCorrect)
        #expect(result.enPassantFromReportedMove == result.enPassantFromLabeledMove)
        #expect(result.castlingFromReportedMove == result.castlingFromLabeledMove)
        #expect(!result.failures.contains { $0.contains("changes the FEN") }, "\(result.failures)")
    }

    /// The four counts add up to the wrong last moves, so none of them can hide one.
    @Test func theCostCountsAddUpToTheWrongLastMoves() {
        let results = [
            evalResult(file: "0.png", lastMoveCorrect: false, castlingFromReportedMove: "KQkq",
                       castlingFromLabeledMove: "KQkq", enPassantFromReportedMove: "-",
                       enPassantFromLabeledMove: "e3"),
            evalResult(file: "1.png", lastMoveCorrect: false, castlingFromReportedMove: "KQk",
                       castlingFromLabeledMove: "KQkq", enPassantFromReportedMove: "-",
                       enPassantFromLabeledMove: "-"),
            evalResult(file: "2.png", lastMoveCorrect: false, castlingFromReportedMove: "KQkq",
                       castlingFromLabeledMove: "KQkq", enPassantFromReportedMove: "-",
                       enPassantFromLabeledMove: "-"),
            evalResult(file: "3.png", detected: false),
            evalResult(file: "4.png"),
        ]
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.lastMoveWrong == 4)
        #expect(summary.wrongLastMoveChangesEnPassant == 1)
        #expect(summary.wrongLastMoveChangesCastling == 1)
        #expect(summary.wrongLastMoveChangesFEN == 2)
        #expect(summary.wrongLastMoveChangesNothing == 1)
        #expect(summary.wrongLastMoveFENNotComparable == 1, "the image with no board")
        #expect(summary.wrongLastMoveChangesFEN + summary.wrongLastMoveChangesNothing
                + summary.wrongLastMoveFENNotComparable == summary.lastMoveWrong)
    }

    @Test func theRetrogradeCountsSeparateThePairFromTheBoard() {
        let results = [
            // A pair the rules reject on a board read exactly right: the pair is the mistake.
            evalResult(file: "0.png", lastMoveCorrect: false, lastMoveCouldHappen: false),
            // The same rejection where the pieces are misread: a consequence, not a pairing fault.
            evalResult(file: "1.png", placementExact: false, lastMoveCorrect: false, lastMoveCouldHappen: false),
            evalResult(file: "2.png", lastMoveCorrect: false, lastMoveCouldHappen: true),
        ]
        let summary = summarize("set", results, excludedLabels: 0)
        #expect(summary.lastMoveRetrogradeIllegal == 2)
        #expect(summary.lastMoveRetrogradeIllegalOnExactPlacement == 1)
        #expect(summary.lastMoveRetrogradeIllegalOnCorrect == 0)
    }
}

// Per-theme numbers. The real screenshot sets carry no theme name in their labels, so the only
// per-theme split they can have is one measured from the board itself.

@Suite("Eval board art families")
struct EvalThemeFamilyTests {
    @Test func theFamilyComesFromTheDarkerSquareColor() {
        // chess.com's green board, its brown board, and a gray one.
        #expect(themeFamily(lightColor: RGB(238, 238, 210), darkColor: RGB(118, 150, 86),
                            squareColorsInverted: false) == "green")
        #expect(themeFamily(lightColor: RGB(240, 217, 181), darkColor: RGB(181, 136, 99),
                            squareColorsInverted: false) == "brown")
        #expect(themeFamily(lightColor: RGB(220, 220, 220), darkColor: RGB(140, 140, 140),
                            squareColorsInverted: false) == "gray")
        #expect(themeFamily(lightColor: RGB(222, 227, 230), darkColor: RGB(140, 162, 173),
                            squareColorsInverted: false) == "blue")
    }

    /// A board drawn with a dark square at the top left is named like any other: the two colors
    /// are ordered by luminance, not by parity.
    @Test func invertedSquareColorsDoNotChangeTheName() {
        let normal = themeFamily(lightColor: RGB(238, 238, 210), darkColor: RGB(118, 150, 86),
                                 squareColorsInverted: false)
        let inverted = themeFamily(lightColor: RGB(118, 150, 86), darkColor: RGB(238, 238, 210),
                                   squareColorsInverted: true)
        #expect(normal == inverted)
    }

    @Test func imagesWithNoBoardAreGroupedSoTheFamiliesAddUp() throws {
        let results = [
            evalResult(file: "0.png", lastMoveCorrect: true, themeFamily: "green"),
            evalResult(file: "1.png", lastMoveCorrect: false, themeFamily: "green"),
            evalResult(file: "2.png", lastMoveCorrect: true, themeFamily: "brown"),
            evalResult(file: "3.png", detected: false),
        ]
        let summary = summarize("real", results, excludedLabels: 0)
        let families = try #require(summary.byThemeFamily)
        #expect(families["green"]?.images == 2)
        #expect(families["green"]?.lastMoveCorrect == 1)
        #expect(families["green"]?.determinate == 2)
        #expect(families["brown"]?.images == 1)
        #expect(families["unmeasured"]?.images == 1, "an image with no board still belongs to the set")
        #expect(families.values.map(\.images).reduce(0, +) == summary.images)
    }
}
