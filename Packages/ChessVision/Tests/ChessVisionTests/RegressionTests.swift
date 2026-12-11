import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

/// Real-screenshot labels from TestData/real/labels.json (usable entries only). The images are
/// read from the repository by path and never copied into test resources.
struct RealLabel {
    var file: String
    var url: URL
    var rect: CGRect
    /// Pieces by Square.index; unknown squares ("?" in the placement) are nil.
    var board: [Piece?]
    var unknownSquares: Set<Int>
    var whiteAtBottom: Bool
    var sideToMove: PieceColor?
    /// Expected last move, castling as the king's move; nil when no highlight is visible.
    var lastMove: (from: Square, to: Square)?

    static let labelsURL = TestData.repo.appendingPathComponent("TestData/real/labels.json")
    static var available: Bool { FileManager.default.fileExists(atPath: labelsURL.path) }

    static func load() throws -> [RealLabel] {
        let entries = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: labelsURL)) as? [[String: Any]])
        return try entries.filter { ($0["usable"] as? Bool) == true }.map { entry in
            let file = try #require(entry["file"] as? String)
            let placement = try #require(entry["placement"] as? String)
            let parsed = try #require(LabelRules.parsePlacement(placement), "\(file): placement \(placement)")
            let r = try #require((entry["board_rect"] as? [NSNumber])?.map(\.doubleValue))
            let text = (entry["last_move"] as? String) ?? ""
            let lastMove = LabelRules.lastMove(text, board: parsed.board)
            #expect(text.isEmpty || lastMove != nil, "\(file): last_move \"\(text)\" is not a UCI move")
            return RealLabel(
                file: file, url: labelsURL.deletingLastPathComponent().appendingPathComponent(file),
                rect: CGRect(x: r[0], y: r[1], width: r[2], height: r[3]), board: parsed.board,
                unknownSquares: parsed.unknown, whiteAtBottom: try #require(entry["white_at_bottom"] as? Bool),
                sideToMove: LabelRules.color(entry["side_to_move"] as? String), lastMove: lastMove)
        }
    }
}

/// End-to-end regression on the labeled test sets, with the labeled pieces standing in for the
/// classifier: board detection, highlights and last move (castling, selected pieces), orientation,
/// side to move and FEN assembly. Every image must pass every check except the listed known
/// limits. Skipped when TestData is absent, unless CHESSVISION_REQUIRE_TESTDATA=1.
@Suite("Regression on labeled screenshots")
struct RegressionTests {
    static func move(_ m: (from: Square, to: Square)?) -> String {
        m.map { $0.from.algebraic + $0.to.algebraic } ?? "none"
    }

    /// Real screenshots that fail with labeled pieces (round-3 baseline of 2026-09-17, pruned to
    /// what still failed with the round-3 sources later that day; see Packages/ChessVision/README.md
    /// Results). The test prints entries that pass again: remove them.
    static let realKnownLimits: [String: KnownLimit] = [
        "raw/real_114.jpeg": KnownLimit(checks: [.sideToMove],
                                        reason: "no highlight, no check, and the player at the top is to move"),
        "raw/real_102.jpeg": KnownLimit(checks: [.orientation, .pieces, .lastMove],
                                        reason: "faint coordinates not read and three promoted black queens: the calibrated placement model reads the board upside down at confidence 0.99; flagged by the promoted-material orientation doubt"),
    ]

    /// Rendered screenshots whose information does not decide the result (readsCoordinateText off).
    static let syntheticKnownLimits: [String: KnownLimit] = [
        "synth_00014.png": KnownLimit(checks: [.orientation, .pieces, .lastMove, .highlights],
                                      reason: "sparse endgame without coordinates: orientation wrong at confidence 0.78, now flagged"),
        "synth_00197.png": KnownLimit(checks: [.orientation, .pieces, .sideToMove],
                                      reason: "sparse endgame without coordinates: orientation wrong (flagged), so the running clock's top player maps to the wrong color"),
    ]

    /// Every usable real screenshot: iPhone, Android, iPad portrait and landscape, website layouts
    /// with eval bars, a dimmed screen, a board cut off by the image edge, Game Review tints,
    /// badges, arrows, castling (king + rook start squares) and a selected third square.
    @Test(.enabled(if: TestData.runs(RealLabel.available)))
    func realScreenshotsWithLabeledPieces() throws {
        try TestData.require(RealLabel.available, "TestData/real/labels.json")
        let labels = try RealLabel.load()
        #expect(labels.count >= 151)
        var checker = LimitChecker(Self.realKnownLimits)
        for label in labels {
            let file = label.file
            let truthCells = DisplayGrid.toCells(label.board, whiteAtBottom: label.whiteAtBottom)
            let recognizer = BoardRecognizer(classifier: FixedClassifier(displayPieces: truthCells))
            let image = try TestData.loadImage(label.url)
            let analysis = try recognizer.analyze(image)
            let result = analysis.result
            let edge = TestData.edgeErrorCells(result.boardRect, label.rect)
            checker.check(edge <= TestData.boardEdgeTolerance, .board, file: file, "edges off by \(edge) cell, \(result.boardRect)")
            checker.check(result.whiteAtBottom == label.whiteAtBottom, .orientation, file: file,
                          "confidence \(result.orientationConfidence)")
            let unknownCells = Set(label.unknownSquares.map { DisplayGrid.cell(of: Square(index: $0)!, whiteAtBottom: label.whiteAtBottom) })
            let displayRight = (0..<64).allSatisfy { unknownCells.contains($0) || analysis.displayPieces[$0] == truthCells[$0] }
            checker.check(displayRight, .displayPieces, file: file, "display pieces differ")
            if result.whiteAtBottom == label.whiteAtBottom {
                let piecesRight = (0..<64).allSatisfy { label.unknownSquares.contains($0) || result.pieces[$0] == label.board[$0] }
                checker.check(piecesRight, .pieces, file: file, "board-space pieces differ")
            } else {
                checker.check(false, .pieces, file: file, "orientation wrong")
            }
            checker.check(Self.move(result.lastMove) == Self.move(label.lastMove), .lastMove, file: file,
                          "\(Self.move(result.lastMove)) expected \(Self.move(label.lastMove))")
            if let side = LabelRules.knownSideToMove(label.sideToMove, board: label.board,
                                                     unknown: label.unknownSquares, hasLastMove: label.lastMove != nil) {
                checker.check(result.suggestedSideToMove == side, .sideToMove, file: file, "\(result.sideToMoveSource)")
            }
            let issues = result.position().validate().filter { $0 != .noLegalMoves && $0 != .sideNotToMoveInCheck }
            checker.check(issues.isEmpty, .legalPosition, file: file, "\(result.position().fen): \(issues)")
            let hidden = TestData.squaresOutsideImage(rect: label.rect, whiteAtBottom: label.whiteAtBottom,
                                                      imageWidth: image.width, imageHeight: image.height).union(label.unknownSquares)
            if !hidden.isEmpty {
                checker.check(!analysis.doubts.isEmpty, .hiddenSquaresFlagged, file: file,
                              "\(hidden.count) squares cannot be read but no doubt was raised")
            }
        }
        checker.report("realScreenshotsWithLabeledPieces", evaluatedFiles: Set(labels.map(\.file)))
    }

    /// All rendered screenshots. The misses are information limits, not detector faults: no
    /// highlight and Black to move (the rule defaults to the bottom player), and sparse endgames
    /// drawn without coordinates.
    @Test(.enabled(if: TestData.runs(TestData.hasSynthetic)))
    func allSyntheticScreenshotsWithLabeledPieces() throws {
        try TestData.require(TestData.hasSynthetic, "TestData/synthetic/labels.json")
        let entries = try TestData.synthetic()
        #expect(entries.count >= 300)
        var checker = LimitChecker(Self.syntheticKnownLimits)
        for entry in entries {
            let file = entry.file
            let board = pieces(fen: entry.placement)
            let display = DisplayGrid.toCells(board, whiteAtBottom: entry.whiteAtBottom)
            let recognizer = BoardRecognizer(classifier: FixedClassifier(displayPieces: display), readsCoordinateText: false)
            let result = try recognizer.analyze(try TestData.loadImage(entry.url)).result
            let edge = TestData.edgeErrorCells(result.boardRect, entry.rect)
            checker.check(edge <= TestData.boardEdgeTolerance, .board, file: file, "edges off by \(edge) cell")
            let orientationRight = result.whiteAtBottom == entry.whiteAtBottom
            checker.check(orientationRight, .orientation, file: file, "confidence \(result.orientationConfidence)")
            checker.check(orientationRight && result.pieces == board, .pieces, file: file, "board-space pieces differ")
            let expected = entry.highlighted ? entry.lastMove?.joined() : nil
            let actual = result.lastMove.map { $0.from.algebraic + $0.to.algebraic }
            checker.check(actual == expected, .lastMove, file: file, "\(actual ?? "none") expected \(expected ?? "none")")
            checker.check(Set(result.highlightedSquares) == entry.highlightedSquares, .highlights, file: file,
                          "\(result.highlightedSquares.map(\.algebraic).sorted()) expected \(entry.highlightedSquares.map(\.algebraic).sorted())")
            if let side = LabelRules.knownSideToMove(entry.sideToMove, board: board, unknown: [],
                                                     hasLastMove: expected != nil) {
                checker.check(result.suggestedSideToMove == side, .sideToMove, file: file, "\(result.sideToMoveSource)")
            }
            let issues = result.position().validate().filter { $0 != .noLegalMoves && $0 != .sideNotToMoveInCheck }
            checker.check(issues.isEmpty, .legalPosition, file: file, "\(result.position().fen): \(issues)")
        }
        checker.report("allSyntheticScreenshotsWithLabeledPieces", evaluatedFiles: Set(entries.map(\.file)))
    }

    /// The rule the evaluation uses for an unlabeled side to move, kept in step here.
    @Test func labelRulesDeriveTheSideToMoveOnlyForTheInitialPosition() throws {
        let start = Position.start.board
        #expect(LabelRules.knownSideToMove(nil, board: start, unknown: [], hasLastMove: false) == .white)
        #expect(LabelRules.knownSideToMove(.black, board: start, unknown: [], hasLastMove: false) == .black)
        #expect(LabelRules.knownSideToMove(nil, board: start, unknown: [], hasLastMove: true) == nil)
        #expect(LabelRules.knownSideToMove(nil, board: start, unknown: [0], hasLastMove: false) == nil)
        #expect(LabelRules.knownSideToMove(nil, board: pieces(fen: "8/8/4k3/8/8/4K3/4P3/8"), unknown: [],
                                           hasLastMove: false) == nil)
    }

    @Test func labelRulesAcceptPromotionsAndUnknownSquares() throws {
        // A promotion last move is compared by from and to, like any other move.
        let board = try #require(LabelRules.parsePlacement("4k3/8/8/8/8/8/8/q3K3")).board
        let promotion = try #require(LabelRules.lastMove("b2a1q", board: board))
        #expect(RegressionTests.move(promotion) == "b2a1")
        #expect(LabelRules.lastMove("", board: board) == nil)
        #expect(LabelRules.lastMove("e2", board: board) == nil)
        // Castling highlighted as king start + rook start needs a king of the castling color on
        // the castled square.
        let castled = try #require(LabelRules.parsePlacement("r4rk1/8/8/8/8/8/8/R4RK1")).board
        #expect(RegressionTests.move(LabelRules.lastMove("e1h1", board: castled)) == "e1g1")
        let blackKingOnG1 = try #require(LabelRules.parsePlacement("r4r2/8/8/8/8/8/8/R4Rk1")).board
        #expect(RegressionTests.move(LabelRules.lastMove("e1h1", board: blackKingOnG1)) == "e1h1")
        // "?" marks squares nobody can see (a board cut off by the image edge).
        let partial = try #require(LabelRules.parsePlacement("?nbk3r/?ppp2pp/?4n2/?7/?7/?2PbNP1/?PP2q1P/?1B1KB2"))
        #expect(partial.unknown == Set((0..<8).map { $0 * 8 }))
        #expect(partial.board[Square("e1")!.index] == Piece(color: .white, kind: .king))
        #expect(LabelRules.parsePlacement("8/8/8/8/8/8/8/9") == nil)
        #expect(LabelRules.parsePlacement("8/8/8/8/8/8/8/7") == nil)
        #expect(LabelRules.parsePlacement("8/8/8/8/8/8/8/8p") == nil)
    }
}
