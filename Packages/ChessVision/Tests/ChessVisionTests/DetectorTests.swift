import ChessCore
import CoreGraphics
import CoreML
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

private func recognizer(pieces: [Piece?] = [Piece?](repeating: nil, count: 64)) -> BoardRecognizer {
    BoardRecognizer(classifier: FixedClassifier(displayPieces: pieces), readsCoordinateText: false)
}

@Suite("Detector: lattice and square colors")
struct DetectorLatticeTests {
    @Test func invertedSquareColorsKeepTheTrueLattice() throws {
        // A dark top-left square (a theme drawn with inverted colors, or a mirrored image) used to
        // shift the lattice by one row onto the UI below the board.
        let board = CGRect(x: 0, y: 420, width: 800, height: 800)
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(board, inverted: true, pieces: [0, 9, 54, 63])
        let detection = try #require(BoardDetector.detect(screen.rgba))
        #expect(TestData.iou(detection.rect, board) > 0.99, "\(detection.rect)")
        #expect(detection.squareColorsInverted)
        #expect(detection.lightColor.distance(to: SyntheticBoard.greenDark) < 6)

        let normal = DetectorScreen(width: 800, height: 1700)
        normal.board(board)
        #expect(try #require(BoardDetector.detect(normal.rgba)).squareColorsInverted == false)
    }

    @Test func invertedSquareColorsAreADoubt() throws {
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(CGRect(x: 0, y: 420, width: 800, height: 800), inverted: true)
        let analysis = try recognizer().analyze(screen.cgImage)
        #expect(analysis.doubts.contains { $0.hasPrefix("square colors inverted") }, "\(analysis.doubts)")
    }

    @Test(arguments: [(-2.0, 0.0), (0.0, -2.0), (-1.7, 0.0), (0.0, 1.8)])
    func boardCutByAboutTwoCellsIsNotShiftedOntoTheScreen(dx: Double, dy: Double) throws {
        // A website layout cropped through two files (or a phone screen through two ranks): the
        // dark panel beside the board matches one square color on half of its cells, which made a
        // lattice moved onto the panel beat the true one running past the image edge.
        let cell = 90.0
        let width = 1100, height = 1000
        var origin = CGPoint(x: 0, y: 100)
        if dx != 0 { origin.x = dx * cell }
        if dy < 0 { origin.y = dy * cell }
        let board = CGRect(x: origin.x, y: dy > 0 ? Double(height) - (8 - dy) * cell : origin.y, width: 8 * cell, height: 8 * cell)
        let screen = DetectorScreen(width: width, height: height, background: RGB(hex: 0x262421))
        screen.fill(CGRect(x: board.maxX + 10, y: 0, width: 300, height: Double(height)), RGB(hex: 0x1F1E1C))
        screen.board(board, pieces: [8, 9, 10, 11, 50, 51, 52, 53])
        let detection = try #require(BoardDetector.detect(screen.rgba))
        #expect(TestData.iou(detection.rect, board) > 0.97, "board \(board), detected \(detection.rect)")
    }

    @Test func boardCutByTwoCellsReportsTheMissingSquares() throws {
        let board = CGRect(x: -180, y: 100, width: 720, height: 720)
        let screen = DetectorScreen(width: 900, height: 1000)
        screen.board(board)
        let analysis = try recognizer().analyze(screen.cgImage)
        let doubt = try #require(analysis.doubts.first { $0.hasPrefix("squares outside the image") }, "\(analysis.doubts)")
        for cell in 0..<64 where cell % 8 < 2 {
            #expect(analysis.displayConfidences[cell] == 0)
        }
        #expect(doubt.contains("a8") && doubt.contains("b1"))
    }
}

@Suite("Detector: several boards")
struct DetectorMultiBoardTests {
    @Test func mainBoardIsChosenOverACleanerThumbnail() throws {
        // The main board has texture and pieces, so it verifies lower than the flat thumbnail.
        let main = CGRect(x: 0, y: 400, width: 1000, height: 1000)
        let thumbnail = CGRect(x: 640, y: 1500, width: 350, height: 350)
        let screen = DetectorScreen(width: 1000, height: 2100)
        screen.board(main, light: RGB(hex: 0xDEE3E6), dark: RGB(hex: 0x8CA2AD), pieces: Set(0..<16).union(48..<64), tints: [20, 28])
        screen.board(thumbnail)
        let image = DetectorScreen.noisy(screen.rgba, in: main, amplitude: 40)
        let detection = try #require(BoardDetector.detect(image))
        #expect(TestData.iou(detection.rect, main) > 0.98, "\(detection.rect) score \(detection.score)")
        #expect(detection.otherBoards.count == 1)
        #expect(detection.otherBoards.first.map { TestData.iou($0, thumbnail) > 0.9 } == true)
    }

    @Test func twoEqualBoardsAreBothFoundAndDoubted() throws {
        let left = CGRect(x: 20, y: 300, width: 480, height: 480)
        let right = CGRect(x: 540, y: 300, width: 480, height: 480)
        let screen = DetectorScreen(width: 1040, height: 1100)
        screen.board(left, pieces: [0, 1, 2])
        screen.board(right, pieces: [60, 61])
        let analysis = try recognizer().analyze(screen.cgImage)
        let chosen = analysis.detection.rect
        #expect(TestData.iou(chosen, left) > 0.98 || TestData.iou(chosen, right) > 0.98)
        #expect(analysis.detection.otherBoards.count == 1)
        #expect(analysis.doubts.contains { $0.hasPrefix("more than one board") }, "\(analysis.doubts)")
    }

    @Test func singleBoardHasNoOtherBoards() throws {
        let screen = DetectorScreen(width: 1000, height: 2100)
        screen.board(CGRect(x: 0, y: 500, width: 1000, height: 1000), pieces: [1, 2, 3])
        let detection = try #require(BoardDetector.detect(screen.rgba))
        #expect(detection.otherBoards.isEmpty)
    }
}

@Suite("Detector: unseen and covered squares")
struct DetectorOcclusionTests {
    @Test func visibleFractionsFollowTheImageEdge() throws {
        // 0.7 of the left file is outside the image, 0.3 of the bottom rank.
        let cell = 100.0
        let board = CGRect(x: -0.7 * cell, y: 300, width: 800, height: 800)
        let screen = DetectorScreen(width: 900, height: Int(300 + 7.7 * cell))
        screen.board(board)
        let detection = try #require(BoardDetector.detect(screen.rgba))
        let visible = BoardReadability.visibleFractions(detection, image: screen.rgba)
        #expect(abs(visible[0] - 0.3) < 0.1)
        #expect(abs(visible[63] - 0.7) < 0.1)
        #expect(visible[27] == 1)
        let readability = BoardReadability.assess(detection, image: screen.rgba,
                                                  predictions: [CellPrediction](repeating: .certain(nil), count: 64),
                                                  labels: [Int](repeating: 0, count: 64), temperature: 1)
        #expect(Set(readability.unseenCells) == Set(stride(from: 0, to: 64, by: 8)), "\(readability.unseenCells)")
    }

    @Test func transparentFileCountsAsOutsideTheImage() throws {
        let board = CGRect(x: 0, y: 300, width: 800, height: 800)
        let screen = DetectorScreen(width: 800, height: 1500)
        screen.board(board, pieces: [7, 15, 55, 63])
        screen.clear(CGRect(x: 700, y: 0, width: 100, height: 1500))
        let rgba = screen.rgba
        #expect(rgba.hasTransparency)
        let analysis = try recognizer().analyze(screen.cgImage)
        #expect(TestData.iou(analysis.detection.rect, board) > 0.98, "\(analysis.detection.rect)")
        let doubt = try #require(analysis.doubts.first { $0.hasPrefix("squares outside the image") }, "\(analysis.doubts)")
        #expect(doubt == "squares outside the image: h1 h2 h3 h4 h5 h6 h7 h8")
        // Opaque images keep every pixel.
        let opaque = DetectorScreen(width: 800, height: 1500)
        opaque.board(board)
        #expect(opaque.rgba.hasTransparency == false)
    }

    @Test func opaqueCardOverTheBoardIsFound() throws {
        let cell = 100.0
        let board = CGRect(x: 0, y: 400, width: 800, height: 800)
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(board, pieces: Set(0..<16).union(48..<64), tints: [44, 36])
        // A result card over rows 2.5 to 5.5 and columns 1 to 7.
        screen.fill(CGRect(x: cell, y: 400 + 2.5 * cell, width: 6 * cell, height: 3 * cell), RGB(hex: 0x262421))
        let analysis = try recognizer().analyze(screen.cgImage)
        let covered = Set(analysis.displayConfidences.indices.filter { analysis.displayConfidences[$0] == 0 })
        for row in 3...4 {
            for column in 1...6 {
                #expect(covered.contains(row * 8 + column), "cell \(row * 8 + column) not reported")
            }
        }
        #expect(!covered.contains(0) && !covered.contains(63))
        #expect(analysis.doubts.contains { $0.hasPrefix("squares covered") }, "\(analysis.doubts)")
    }

    @Test func whiteBannerAcrossTheBoardIsFound() throws {
        let board = CGRect(x: 0, y: 400, width: 800, height: 800)
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(board, pieces: [8, 9, 10])
        screen.fill(CGRect(x: 30, y: 400 + 330, width: 740, height: 140), RGB(255, 255, 255))
        let analysis = try recognizer().analyze(screen.cgImage)
        #expect(analysis.doubts.contains { $0.hasPrefix("squares covered") }, "\(analysis.doubts)")
    }

    @Test func highlightsAndPiecesAreNotCovers() throws {
        // Last-move tints on adjacent squares, on a normal and on a low-contrast board.
        for (light, dark) in [(SyntheticBoard.greenLight, SyntheticBoard.greenDark), (RGB(hex: 0xEAF0F8), RGB(hex: 0xB0D1EE))] {
            let screen = DetectorScreen(width: 800, height: 1700)
            screen.board(CGRect(x: 0, y: 400, width: 800, height: 800), light: light, dark: dark,
                         pieces: Set(0..<16).union(48..<64), tints: [52, 44, 13, 21])
            let detection = try #require(BoardDetector.detect(screen.rgba))
            #expect(BoardOcclusion.coveredCells(detection, image: screen.rgba).isEmpty)
        }
    }

    @Test func coverRuleNeedsOneColorAcrossBothSquareColors() {
        let light = RGB(235, 236, 208), dark = RGB(115, 149, 82)
        func board(_ override: [Int: RGB]) -> [[RGB?]] {
            (0..<64).map { cell in
                let color = override[cell] ?? ((cell / 8 + cell % 8) % 2 == 0 ? light : dark)
                return [color, color, color, color]
            }
        }
        // An opaque dark cover over cells 27, 28, 35 and 36 (two light, two dark squares): all covered.
        let card = RGB(38, 36, 33)
        #expect(Set(BoardOcclusion.coveredCells(sides: board([27: card, 28: card, 35: card, 36: card]), light: light, dark: dark))
                == [27, 28, 35, 36])
        // The same color on one isolated square (a strong tint on a low-contrast board): nothing.
        #expect(BoardOcclusion.coveredCells(sides: board([27: card]), light: light, dark: dark).isEmpty)
        // A 50% yellow tint on two adjacent squares keeps them apart: nothing.
        let tintLight = light * 0.5 + RGB(255, 255, 51) * 0.5, tintDark = dark * 0.5 + RGB(255, 255, 51) * 0.5
        #expect(BoardOcclusion.coveredCells(sides: board([27: tintLight, 28: tintDark]), light: light, dark: dark).isEmpty)
        // A tint that makes a light square look exactly like its dark neighbors: nothing.
        #expect(BoardOcclusion.coveredCells(sides: board([27: dark]), light: light, dark: dark).isEmpty)
    }
}

@Suite("Detector: size limits")
struct DetectorSizeTests {
    @Test func tinySquaresAreADoubt() throws {
        let small = DetectorScreen(width: 200, height: 420)
        small.board(CGRect(x: 10, y: 100, width: 160, height: 160))
        let analysis = try recognizer().analyze(small.cgImage)
        #expect(analysis.detection.cellSize < BoardReadability.minimumCellSize)
        #expect(analysis.doubts.contains { $0.hasPrefix("squares too small") }, "\(analysis.doubts)")

        let normal = DetectorScreen(width: 400, height: 840)
        normal.board(CGRect(x: 20, y: 200, width: 320, height: 320))
        #expect(!(try recognizer().analyze(normal.cgImage).doubts.contains { $0.hasPrefix("squares too small") }))
    }

    @Test func largeImagesAreAnalyzedScaledDownWithRectsInSourcePixels() throws {
        let board = CGRect(x: 3000, y: 200, width: 2600, height: 2600)
        let screen = DetectorScreen(width: 6200, height: 3000)
        screen.board(board, pieces: [0, 1, 62, 63])
        let image = screen.cgImage
        let bounded = try #require(RGBAImage.bounded(cgImage: image))
        #expect(max(bounded.image.width, bounded.image.height) == RGBAImage.maximumAnalyzedSide)
        let analysis = try recognizer().analyze(image)
        #expect(TestData.iou(analysis.result.boardRect, board) > 0.99, "\(analysis.result.boardRect)")
        #expect(abs(analysis.result.boardImage.width - 2600) <= 4)
        #expect(!analysis.doubts.contains { $0.hasPrefix("squares too small") })
    }

    @Test func largeCellsAreFitExactly() throws {
        // Cells of 500 px: the lattice origin search steps at most 1.5 px, below the width of an
        // edge peak.
        let board = CGRect(x: 0, y: 48, width: 4000, height: 4000)
        let screen = DetectorScreen(width: 4000, height: 4096)
        screen.board(board)
        let detection = try #require(BoardDetector.detect(screen.rgba))
        #expect(abs(detection.cellSize - 500) < 1, "\(detection.rect)")
        #expect(abs(detection.originY - 48) < 2)
    }
}

@Suite("Detector: classifier outputs and calibration")
struct DetectorClassifierTests {
    @Test func outputRowsAcceptBatchLayouts() throws {
        let values = (0..<(64 * 13)).map(Float.init)
        for shape in [[64, 13], [1, 1, 64, 13], [64, 13, 1, 1]] {
            let rows = try CoreMLSquareClassifier.rows(values, shape: shape, batch: 64, width: 13, name: "logits")
            #expect(rows.count == 64)
            #expect(rows[1][0] == 13)
        }
        #expect(throws: ModelLoadError.self) {
            try CoreMLSquareClassifier.rows(values, shape: [13, 64], batch: 64, width: 13, name: "logits")
        }
        let highlight = (0..<64).map(Float.init)
        for shape in [[64, 1], [1, 1, 64, 1], [64]] {
            #expect(try CoreMLSquareClassifier.rows(highlight, shape: shape, batch: 64, width: 1, name: "highlight")[5] == [5])
        }
    }

    @Test func batchPlanPadsAndSplits() {
        #expect(CoreMLSquareClassifier.batchPlan(count: 64, accepted: [64]).map { [$0.crops, $0.batch] } == [[64, 64]])
        #expect(CoreMLSquareClassifier.batchPlan(count: 5, accepted: [64]).map { [$0.crops, $0.batch] } == [[5, 64]])
        #expect(CoreMLSquareClassifier.batchPlan(count: 70, accepted: [64]).map { [$0.crops, $0.batch] } == [[64, 64], [6, 64]])
        #expect(CoreMLSquareClassifier.batchPlan(count: 5, accepted: Array(1...64)).map { [$0.crops, $0.batch] } == [[5, 5]])
    }

    @Test func fixedBatchModelsWithEitherOutputLayout() async throws {
        let fourD = try CoreMLSquareClassifier(modelURL: try await DetectorFixtures.compiledModel("fixed64_4d"), computeUnits: .cpuOnly)
        let twoD = try CoreMLSquareClassifier(modelURL: try await DetectorFixtures.compiledModel("fixed64_2d"), computeUnits: .cpuOnly)
        #expect(fourD.batchSizes == [64] && twoD.batchSizes == [64])
        #expect(fourD.inputSize == 64)
        #expect(fourD.confidenceTemperature == 0.5)
        #expect(twoD.confidenceTemperature == CoreMLSquareClassifier.defaultTemperature)

        let perCrop = 3 * 64 * 64
        let crops = (0..<(64 * perCrop)).map { Float(($0 * 7919) % 1000) / 1000 }
        let a = try fourD.classify(crops: crops), b = try twoD.classify(crops: crops)
        #expect(a.count == 64 && b.count == 64)
        #expect(zip(a, b).allSatisfy { x, y in zip(x.probabilities, y.probabilities).allSatisfy { abs($0 - $1) < 1e-4 } })
        #expect(a.allSatisfy { $0.highlightProbability != nil })
        // Five crops are padded to the fixed batch and give the same predictions.
        let five = try fourD.classify(crops: Array(crops[0..<(5 * perCrop)]))
        #expect(five.count == 5)
        #expect(zip(five, a).allSatisfy { x, y in zip(x.probabilities, y.probabilities).allSatisfy { abs($0 - $1) < 1e-4 } })
    }

    @Test func calibrationSharpensWithoutReordering() {
        let prediction = CellPrediction(probabilities: [0.02, 0.9, 0.05, 0.03] + [Float](repeating: 0, count: 9))
        let same = SquareCalibration.probabilities(prediction, temperature: 1)
        #expect(abs(same[1] - 0.9) < 1e-5)
        let sharp = SquareCalibration.probabilities(prediction, temperature: 0.39)
        #expect(sharp[1] > 0.99)
        #expect(sharp[2] > sharp[3] && sharp[3] > sharp[0])
        #expect(abs(sharp.reduce(0, +) - 1) < 1e-9)
        // A label-smoothed 0.95 on one class is certain; a 0.6 / 0.35 split stays doubtful.
        let smoothed = CellPrediction(probabilities: [0.95] + [Float](repeating: 0.05 / 12, count: 12))
        #expect(SquareCalibration.confidences([smoothed], labels: [0], temperature: 0.39)[0] > BoardRecognizer.confidentSquareProbability)
        let split = CellPrediction(probabilities: [0.6, 0.35] + [Float](repeating: 0.05 / 11, count: 11))
        #expect(SquareCalibration.confidences([split], labels: [0], temperature: 0.39)[0] < BoardRecognizer.confidentSquareProbability)
    }

    @Test func uncertainSquaresUseCalibratedConfidence() throws {
        // Every cell 0.75 empty / 0.2 white pawn: above the old 0.5 cutoff, below the calibrated one.
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(CGRect(x: 0, y: 400, width: 800, height: 800))
        var probabilities = [Float](repeating: 0.05 / 11, count: 13)
        probabilities[0] = 0.75
        probabilities[1] = 0.2
        let recognizer = BoardRecognizer(classifier: ConstantClassifier(probabilities: probabilities, confidenceTemperature: 0.39),
                                         readsCoordinateText: false)
        let analysis = try recognizer.analyze(screen.cgImage)
        #expect(analysis.doubts.contains { $0.hasPrefix("uncertain squares") }, "\(analysis.doubts)")
    }
}

@Suite("Detector: real screenshots")
struct DetectorRealScreenshotTests {
    static var available: Bool { RealLabel.available }
    static var hasReal011: Bool {
        FileManager.default.fileExists(atPath: DetectorFixtures.realImage("real_011.png").path)
    }

    /// real_082 and real_083 are chess.com boards drawn with inverted square colors.
    @Test(.enabled(if: TestData.runs(DetectorRealScreenshotTests.available)), arguments: ["raw/real_082.jpeg", "raw/real_083.jpeg"])
    func invertedSquareColorsAreFoundAndDoubted(file: String) throws {
        try TestData.require(DetectorRealScreenshotTests.available, "TestData/real/labels.json")
        let label = try #require(try RealLabel.load().first { $0.file == file })
        let display = DisplayGrid.toCells(label.board, whiteAtBottom: label.whiteAtBottom)
        let analysis = try recognizer(pieces: display).analyze(try TestData.loadImage(label.url))
        #expect(TestData.iou(analysis.result.boardRect, label.rect) > 0.97, "\(analysis.result.boardRect)")
        #expect(analysis.detection.squareColorsInverted)
        #expect(analysis.doubts.contains { $0.hasPrefix("square colors inverted") })
    }

    /// real_011 has its a-file transparent: recognition must not be confident.
    @Test(.enabled(if: TestData.runs(DetectorRealScreenshotTests.hasReal011)))
    func transparentFileIsNotReadAsConfidentEmptySquares() throws {
        try TestData.require(DetectorRealScreenshotTests.hasReal011, "TestData/real/raw/real_011.png")
        let image = try TestData.loadImage(DetectorFixtures.realImage("real_011.png"))
        let analysis = try recognizer().analyze(image)
        #expect(analysis.doubts.contains { $0.hasPrefix("squares outside the image") }, "\(analysis.doubts)")
        #expect(throws: RecognitionError.self) { try recognizer().recognize(image) }
    }
}
