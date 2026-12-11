import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

@Suite("Recognizer pipeline")
struct RecognizerTests {
    @Test func resamplerKeepsFlatColorsAndCellLayout() {
        let board = CGRect(x: 10, y: 30, width: 400, height: 400)
        let image = SyntheticBoard.render(width: 420, height: 460, board: board)
        let batch = BoardResampler.cellBatch(image, x: 10, y: 30, size: 400, cell: 64)
        #expect(batch.count == 64 * 3 * 64 * 64)
        // Row 3 has no piece discs: cell (3, 0) is dark ((row + column) odd), (3, 1) light;
        // sample the green channel near a corner.
        let plane = 64 * 64
        func green(cell: Int) -> Float {
            let index: Int = cell * 3 * plane + plane + 8 * 64 + 8
            return batch[index]
        }
        let darkGreen: Float = Float(0x95) / 255
        let lightGreen: Float = Float(0xEC) / 255
        #expect(abs(green(cell: 24) - darkGreen) < 0.01)
        #expect(abs(green(cell: 25) - lightGreen) < 0.01)
    }

    @Test func modelMissingIsAClearError() {
        do {
            _ = try CoreMLSquareClassifier(modelURL: URL(fileURLWithPath: "/nonexistent/PieceClassifier.mlmodelc"))
            Issue.record("expected an error")
        } catch let error as ModelLoadError {
            #expect(error.description.contains("PieceClassifier"))
            #expect(error.localizedDescription.contains("PieceClassifier.mlmodelc is missing"))
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test func bundledInitializerMatchesModelPresence() {
        if TestData.required {
            // Scripts and CI: the bundled model must exist and load.
            #expect(CoreMLSquareClassifier.bundledModelURL != nil, "PieceClassifier.mlmodelc is missing and CHESSVISION_REQUIRE_TESTDATA=1")
            #expect(throws: Never.self) { try BoardRecognizer() }
        } else if CoreMLSquareClassifier.bundledModelURL == nil {
            #expect(throws: ModelLoadError.self) { try BoardRecognizer() }
        } else {
            #expect(throws: Never.self) { try BoardRecognizer() }
        }
    }

    /// Full pipeline on rendered screenshots with the labeled pieces standing in for the model:
    /// board, orientation, highlight, side to move and FEN.
    @Test(.enabled(if: TestData.runs(TestData.hasSynthetic)))
    func pipelineWithLabeledPieces() throws {
        try TestData.require(TestData.hasSynthetic, "TestData/synthetic/labels.json")
        let entries = Array(try TestData.synthetic().prefix(40))
        var checker = LimitChecker(RegressionTests.syntheticKnownLimits)
        for entry in entries {
            let board = pieces(fen: entry.placement)
            let display = DisplayGrid.toCells(board, whiteAtBottom: entry.whiteAtBottom)
            let recognizer = BoardRecognizer(classifier: FixedClassifier(displayPieces: display), readsCoordinateText: false)
            let analysis = try recognizer.analyze(try TestData.loadImage(entry.url))
            let result = analysis.result
            let edge = TestData.edgeErrorCells(result.boardRect, entry.rect)
            checker.check(edge <= TestData.boardEdgeTolerance, .board, file: entry.file, "edges off by \(edge) cell")
            let orientationRight = result.whiteAtBottom == entry.whiteAtBottom
            checker.check(orientationRight, .orientation, file: entry.file, "confidence \(result.orientationConfidence)")
            checker.check(orientationRight && result.pieces == board, .pieces, file: entry.file, "board-space pieces differ")
            let expectedMove = entry.highlighted ? entry.lastMove?.joined() : nil
            let actual = result.lastMove.map { $0.from.algebraic + $0.to.algebraic }
            checker.check(actual == expectedMove, .lastMove, file: entry.file, "\(actual ?? "none") expected \(expectedMove ?? "none")")
            // The board crop is the detected rectangle clipped to the screenshot.
            let visibleWidth = min(result.boardRect.maxX, CGFloat(analysis.detection.originX + 8 * analysis.detection.cellSize))
                - max(result.boardRect.minX, 0)
            #expect(abs(CGFloat(result.boardImage.width) - visibleWidth) <= 3, "\(entry.file)")
            #expect(!result.position().fen.isEmpty)
        }
        #expect(entries.count == 40)
        // Known limits that now pass are reported by allSyntheticScreenshotsWithLabeledPieces.
    }

    @Test(.enabled(if: TestData.runs(TestData.hasSynthetic)))
    func coordinateTextRecognition() throws {
        try TestData.require(TestData.hasSynthetic, "TestData/synthetic/labels.json")
        // Vision reads the composed label strips; skip boards without coordinates.
        let entries = try TestData.synthetic().filter(\.coordinatesShown).prefix(6)
        #expect(entries.count == 6)
        var decided = 0
        for entry in entries {
            let rgba = try #require(RGBAImage(cgImage: try TestData.loadImage(entry.url)))
            let detection = try #require(BoardDetector.detect(rgba))
            let glyphs = CoordinateReader.glyphs(rgba, detection: detection)
            let shape = CoordinateReader.shapeLogOdds(letters: glyphs.letters, digits: glyphs.digits)
            #expect(shape != 0, "\(entry.file): no glyph evidence")
            if shape != 0 { #expect((shape > 0) == entry.whiteAtBottom, "\(entry.file): glyph shapes \(shape)") }
            let (text, transcript) = CoordinateReader.textLogOdds(letters: glyphs.letters, digits: glyphs.digits)
            if text != 0 {
                decided += 1
                #expect((text > 0) == entry.whiteAtBottom, "\(entry.file): read \(transcript)")
            }
        }
        #expect(decided >= 4)
    }

    /// The bundled model on every rendered screenshot (29 piece sets): every square right in
    /// display space, and every placement exact except the known orientation limits.
    @Test(.enabled(if: TestData.runs(TestData.hasSynthetic && TestData.hasModel)))
    func bundledModelRecognizesSyntheticScreenshots() throws {
        try TestData.require(TestData.hasSynthetic, "TestData/synthetic/labels.json")
        try TestData.require(TestData.hasModel, "PieceClassifier.mlmodelc")
        let recognizer = try BoardRecognizer()
        let entries = try TestData.synthetic()
        #expect(entries.count >= 300)
        var checker = LimitChecker(RegressionTests.syntheticKnownLimits)
        var displaySquares = 0
        for entry in entries {
            let result: RecognitionResult
            do {
                result = try recognizer.recognize(try TestData.loadImage(entry.url))
            } catch RecognitionError.lowConfidence(let partial) {
                result = partial
            }
            let board = pieces(fen: entry.placement)
            let display = DisplayGrid.toCells(result.pieces, whiteAtBottom: result.whiteAtBottom)
            let truth = DisplayGrid.toCells(board, whiteAtBottom: entry.whiteAtBottom)
            let right = zip(display, truth).filter { $0 == $1 }.count
            displaySquares += right
            checker.check(right == 64, .displayPieces, file: entry.file, "\(64 - right) squares wrong in display space")
            checker.check(result.pieces == board, .pieces, file: entry.file, "placement \(result.position().fen)")
        }
        let accuracy = Double(displaySquares) / Double(64 * entries.count)
        #expect(accuracy >= 0.999, "display-space square accuracy \(accuracy)")
        checker.report("bundledModelRecognizesSyntheticScreenshots", evaluatedFiles: Set(entries.map(\.file)))
    }

    /// Real screenshots the bundled model misreads (model 1.1.0, round-3 sources on 2026-09-17).
    /// The stain and the helmet pawns that model 1.0.0 misread (real_107, real_146) are right
    /// since the round-3 augmentations (training/README.md, "Results").
    static let realModelKnownLimits: [String: KnownLimit] = [
        "raw/real_081.jpeg": KnownLimit(checks: [.displayPieces], reason: "confetti read as a knight on g5"),
        "raw/real_144.jpg": KnownLimit(checks: [.displayPieces], reason: "event piece set: Black pieces read as White"),
    ]

    /// The bundled model on every usable real screenshot: every known square right in display
    /// space (orientation is covered by RegressionTests) except the listed model limits.
    @Test(.enabled(if: TestData.runs(RealLabel.available && TestData.hasModel)))
    func bundledModelRecognizesRealScreenshots() throws {
        try TestData.require(RealLabel.available, "TestData/real/labels.json")
        try TestData.require(TestData.hasModel, "PieceClassifier.mlmodelc")
        let recognizer = try BoardRecognizer()
        let labels = try RealLabel.load()
        #expect(labels.count >= 151)
        var checker = LimitChecker(Self.realModelKnownLimits)
        var squares = 0, right = 0
        for label in labels {
            let result: RecognitionResult
            do {
                result = try recognizer.recognize(try TestData.loadImage(label.url))
            } catch RecognitionError.lowConfidence(let partial) {
                result = partial
            }
            let display = DisplayGrid.toCells(result.pieces, whiteAtBottom: result.whiteAtBottom)
            let truth = DisplayGrid.toCells(label.board, whiteAtBottom: label.whiteAtBottom)
            let unknownCells = Set(label.unknownSquares.map { DisplayGrid.cell(of: Square(index: $0)!, whiteAtBottom: label.whiteAtBottom) })
            let known = (0..<64).filter { !unknownCells.contains($0) }
            let correct = known.filter { display[$0] == truth[$0] }.count
            squares += known.count
            right += correct
            checker.check(correct == known.count, .displayPieces, file: label.file, "\(known.count - correct) squares wrong in display space")
        }
        let accuracy = Double(right) / Double(max(squares, 1))
        #expect(accuracy >= 0.99, "display-space square accuracy \(accuracy)")
        checker.report("bundledModelRecognizesRealScreenshots", evaluatedFiles: Set(labels.map(\.file)))
    }
}

/// `recognize` must throw `RecognitionError.lowConfidence` for every kind of doubt and return
/// normally for a clean result. The classifier is scripted, so these need no model or TestData.
@Suite("Low-confidence gate")
struct LowConfidenceGateTests {
    static let boardRect = CGRect(x: 40, y: 200, width: 520, height: 520)

    static func image() throws -> CGImage {
        try #require(SyntheticBoard.render(width: 600, height: 1000, board: boardRect).makeCGImage())
    }

    /// Start position predictions in display space (White at the bottom), all certain.
    static func startPredictions() -> [CellPrediction] {
        DisplayGrid.toCells(Position.start.board, whiteAtBottom: true).map { CellPrediction.certain($0) }
    }

    static func prediction(_ probabilities: [(Piece?, Float)]) -> CellPrediction {
        var p = [Float](repeating: 0, count: 13)
        for (piece, probability) in probabilities { p[PieceClasses.index(of: piece)] = probability }
        return CellPrediction(probabilities: p)
    }

    /// Runs `recognize` and returns the doubts carried by a lowConfidence error ([] when it did not throw).
    static func doubts(_ predictions: [CellPrediction]) throws -> [String] {
        let recognizer = BoardRecognizer(classifier: ScriptedClassifier(predictions: predictions), readsCoordinateText: false)
        let image = try image()
        let analysis = try recognizer.analyze(image)
        do {
            _ = try recognizer.recognize(image)
            #expect(analysis.doubts.isEmpty, "recognize returned normally although analyze found doubts \(analysis.doubts)")
            return []
        } catch RecognitionError.lowConfidence(let result) {
            #expect(!analysis.doubts.isEmpty, "recognize threw lowConfidence without doubts")
            #expect(result.pieces == analysis.result.pieces)
            return analysis.doubts
        }
    }

    @Test func cleanStartPositionDoesNotThrow() throws {
        #expect(try Self.doubts(Self.startPredictions()) == [])
    }

    @Test func squareBelowHalfProbabilityThrows() throws {
        var predictions = Self.startPredictions()
        // d5 (display row 3, column 3): empty at 0.45, a white pawn at 0.35.
        predictions[27] = Self.prediction([(nil, 0.45), (Piece(color: .white, kind: .pawn), 0.35), (Piece(color: .black, kind: .pawn), 0.2)])
        let doubts = try Self.doubts(predictions)
        #expect(doubts.contains { $0.hasPrefix("uncertain squares:") && $0.contains("d5") }, "\(doubts)")
    }

    @Test func impossiblePositionThrows() throws {
        var predictions = Self.startPredictions()
        // A second white king on e4 with certainty: nothing to relabel it to.
        predictions[36] = CellPrediction.certain(Piece(color: .white, kind: .king))
        let doubts = try Self.doubts(predictions)
        #expect(doubts.contains { $0.hasPrefix("impossible position:") }, "\(doubts)")
    }

    @Test func repairedPositionThrows() throws {
        var predictions = Self.startPredictions()
        // A second white king on e4 at 0.55 with "empty" at 0.45: the repair empties the square.
        predictions[36] = Self.prediction([(Piece(color: .white, kind: .king), 0.55), (nil, 0.45)])
        let doubts = try Self.doubts(predictions)
        #expect(doubts.contains { $0.hasPrefix("relabeled to make the position possible:") && $0.contains("e4") }, "\(doubts)")
    }

    @Test func weakBoardVerificationThrows() throws {
        // Seeded noise that the detector takes for a small board is verified weakly; whenever a
        // board is found with a score below confidentBoardScore, recognize must throw.
        var weakBoards = 0
        for seed in UInt64(1)...40 {
            var generator = SeededGenerator(seed: seed)
            var data = [UInt8](repeating: 255, count: 300 * 600 * 4)
            for i in 0..<data.count where i % 4 != 3 { data[i] = UInt8.random(in: 0...255, using: &generator) }
            let noise = RGBAImage(width: 300, height: 600, data: data)
            guard let detection = BoardDetector.detect(noise), Float(detection.score) < BoardRecognizer.confidentBoardScore else { continue }
            weakBoards += 1
            let cgImage = try #require(noise.makeCGImage())
            let recognizer = BoardRecognizer(classifier: FixedClassifier(displayPieces: [Piece?](repeating: nil, count: 64)),
                                             readsCoordinateText: false)
            do {
                _ = try recognizer.recognize(cgImage)
                Issue.record("seed \(seed): board score \(detection.score) returned without lowConfidence")
            } catch RecognitionError.lowConfidence {
                let doubts = try recognizer.analyze(cgImage).doubts
                #expect(doubts.contains { $0.hasPrefix("weak board verification") }, "seed \(seed): \(doubts)")
            } catch RecognitionError.boardNotFound {
                // The recognizer may reject what the bare detector accepted; that is safe too.
            }
        }
        print("weakBoardVerificationThrows: \(weakBoards) of 40 noise images gave a weakly verified board")
    }

    /// Tinted squares in two colors that read as no move: the board carries marks the recognizer
    /// cannot account for and it reports no last move, so it says so instead of staying silent.
    /// Both squares are empty, so no pair can be a move whatever the colors are; what decides is
    /// whether the two tints are one color.
    @Test func tintsInSeveralColorsThatFormNoMoveAreDoubted() throws {
        let yellow = SyntheticBoard.highlight, blue = RGB(hex: 0x3366FF)
        // d5 (display cell 27, a light square) and e5 (cell 28, a dark one), both empty.
        let board = pieces(fen: "7k/8/8/8/8/8/8/K7")
        func doubts(_ tints: [Int: RGB]) throws -> (lines: [String], groups: Int) {
            let image = try #require(SyntheticBoard.render(width: 600, height: 1000, board: Self.boardRect,
                                                           tints: tints).makeCGImage())
            let recognizer = BoardRecognizer(classifier: FixedClassifier(
                displayPieces: DisplayGrid.toCells(board, whiteAtBottom: true)), readsCoordinateText: false)
            let analysis = try recognizer.analyze(image)
            #expect(analysis.result.lastMove == nil, "the test board must read as no move")
            #expect(analysis.tintedCells.count == 2, "both squares must measure as tinted: \(analysis.tintedCells)")
            return (analysis.doubts, Set(analysis.tintGroups).count)
        }
        let twoColors = try doubts([27: yellow, 28: blue])
        #expect(twoColors.groups == 2, "the two tints must be different colors")
        #expect(twoColors.lines.contains("tinted squares in several colors that form no move: d5 e5"),
                "\(twoColors.lines)")
        // One color over two squares of different parities is one tint at one opacity: no doubt.
        let oneColor = try doubts([27: yellow, 28: yellow])
        #expect(oneColor.groups == 1, "one tint color over two squares must stay one group")
        #expect(!oneColor.lines.contains { $0.hasPrefix("tinted squares in several colors") },
                "\(oneColor.lines)")
    }

    /// The doubts a caller outside the package sees: `RecognitionResult.doubts` names each case
    /// with the squares it is about, and prints the same line the diagnostics print.
    @Test func doubtsAreReportedAsCasesWithTheirSquares() throws {
        var predictions = Self.startPredictions()
        predictions[27] = Self.prediction([(nil, 0.45), (Piece(color: .white, kind: .pawn), 0.35), (Piece(color: .black, kind: .pawn), 0.2)])
        let recognizer = BoardRecognizer(classifier: ScriptedClassifier(predictions: predictions), readsCoordinateText: false)
        let image = try Self.image()
        let analysis = try recognizer.analyze(image)
        // d5 in display space is d5 on the board: White is at the bottom of the drawn board.
        #expect(analysis.result.doubts.contains(.uncertainSquares([Square("d5")!])), "\(analysis.result.doubts)")
        #expect(analysis.result.doubts.map(\.description) == analysis.doubts)
        do {
            _ = try recognizer.recognize(image)
            Issue.record("recognize returned although the result carries doubts")
        } catch RecognitionError.lowConfidence(let result) {
            #expect(result.doubts == analysis.result.doubts)
        }
        // A confident result carries none.
        let clean = BoardRecognizer(classifier: ScriptedClassifier(predictions: Self.startPredictions()), readsCoordinateText: false)
        #expect(try clean.recognize(image).doubts.isEmpty)
    }

    /// The doubt cases, so the table below is complete by construction. `DoubtKind.of` switches
    /// over every `RecognitionDoubt` case with no default, so a new doubt does not compile until
    /// it is named here, and `allCases` then makes `everyDoubtCasePrintsItsLine` fail until it has
    /// an example and an expected line. (The old `lines.count == 11` could not fail: a Swift
    /// dictionary literal traps on duplicate keys, so its count is the number of entries written.)
    enum DoubtKind: CaseIterable {
        case weakBoard, squaresOutsideImage, squaresCovered, squaresTooSmall, severalBoards
        case invertedSquareColors, uncertainSquares, impossiblePosition, relabeledSquares
        case orientation, sideToMove, unreadableHighlight, unfamiliarBoardArt

        static func of(_ doubt: RecognitionDoubt) -> DoubtKind {
            switch doubt {
            case .weakBoard: .weakBoard
            case .squaresOutsideImage: .squaresOutsideImage
            case .squaresCovered: .squaresCovered
            case .squaresTooSmall: .squaresTooSmall
            case .severalBoards: .severalBoards
            case .invertedSquareColors: .invertedSquareColors
            case .uncertainSquares: .uncertainSquares
            case .impossiblePosition: .impossiblePosition
            case .relabeledSquares: .relabeledSquares
            case .orientation: .orientation
            case .sideToMove: .sideToMove
            case .unreadableHighlight: .unreadableHighlight
            case .unfamiliarBoardArt: .unfamiliarBoardArt
            }
        }
    }

    /// Every case prints the line the evaluation and the logs have always printed.
    @Test func everyDoubtCasePrintsItsLine() {
        let squares = [Square("a1")!, Square("h8")!]
        let lines: [RecognitionDoubt: String] = [
            .weakBoard(score: 0.3125): "weak board verification 0.31",
            .squaresOutsideImage(squares): "squares outside the image: a1 h8",
            .squaresCovered(squares): "squares covered by something drawn over the board: a1 h8",
            .squaresTooSmall(cellPixels: 17.4): "squares too small to read reliably: 17 px",
            .severalBoards(count: 3): "more than one board in the image (3 found)",
            .invertedSquareColors: "square colors inverted (dark top-left square): unusual theme or mirrored image",
            .uncertainSquares(squares): "uncertain squares: a1 h8",
            .impossiblePosition(reason: "two white kings"): "impossible position: two white kings",
            .relabeledSquares(squares, detail: "a1 K->-"): "relabeled to make the position possible: a1 K->-",
            .orientation(reason: "orientation not confirmed by coordinates (confidence 0.60)"):
                "orientation not confirmed by coordinates (confidence 0.60)",
            .sideToMove(reason: "side to move from a highlighted move the piece cannot make (g7d8)"):
                "side to move from a highlighted move the piece cannot make (g7d8)",
            .unreadableHighlight(squares): "tinted squares in several colors that form no move: a1 h8",
            .unfamiliarBoardArt(reason: "light square saturation 0.61 above the trained 0.42"):
                "board art outside the trained range: light square saturation 0.61 above the trained 0.42",
        ]
        for (doubt, line) in lines {
            #expect(doubt.description == line)
        }
        // Every case of the enum is in the table, and each entry is a different case.
        let kinds = lines.keys.map(DoubtKind.of)
        for kind in DoubtKind.allCases {
            #expect(kinds.contains(kind), "RecognitionDoubt.\(kind) has no line in this table")
        }
        #expect(Set(kinds).count == lines.count, "two entries are the same case")
    }
}

@Suite("Crops of boards cut off by the image edge")
struct CutOffCropTests {
    @Test func cellsOutsideTheImageShowTheSquareColor() throws {
        // The board starts 45% of a cell left of the image. A dark vertical line at the image's
        // left edge stands in for a piece outline: repeating edge pixels would smear it across
        // the missing part of every cut cell.
        let cell = 60.0
        let board = CGRect(x: -0.45 * cell, y: 100, width: 8 * cell, height: 8 * cell)
        let rendered = SyntheticBoard.render(width: 520, height: 700, board: board)
        var data = rendered.data
        for y in 100..<(100 + 8 * 60) {
            for x in 0..<2 {
                let p = (y * rendered.width + x) * 4
                data[p] = 20; data[p + 1] = 20; data[p + 2] = 20
            }
        }
        let image = RGBAImage(width: rendered.width, height: rendered.height, data: data)
        let detection = try #require(BoardDetector.detect(image))
        #expect(TestData.iou(detection.rect, board) > 0.98)
        let fill = BoardResampler.fillColors(detection, imageWidth: image.width, imageHeight: image.height)
        let batch = BoardResampler.cellBatch(image, x: detection.originX, y: detection.originY,
                                             size: detection.cellSize * 8, cell: 64, fill: fill)
        // Row 3 (no piece discs), column 0: a dark cell ((3 + 0) odd). Sample the green channel in
        // the missing left part of the crop (x 4...20 of 64 is outside the image).
        let plane = 64 * 64
        let cellIndex = 3 * 8
        var worst: Float = 0
        for y in stride(from: 8, to: 56, by: 8) {
            for x in 4...20 {
                let green = batch[cellIndex * 3 * plane + plane + y * 64 + x]
                worst = max(worst, abs(green - Float(SyntheticBoard.greenDark.g) / 255))
            }
        }
        #expect(worst < 0.03, "missing part of the cut cell differs from the square color by \(worst)")
    }
}
