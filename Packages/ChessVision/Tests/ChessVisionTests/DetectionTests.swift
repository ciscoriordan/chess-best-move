import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

@Suite("Board detection")
struct DetectionTests {
    @Test func flatBoardOnDarkBackground() throws {
        let board = CGRect(x: 37, y: 211, width: 520, height: 520)
        let image = SyntheticBoard.render(width: 600, height: 1200, board: board)
        let detection = try #require(BoardDetector.detect(image))
        #expect(TestData.iou(detection.rect, board) > 0.99)
        #expect(detection.score > 0.8)
        #expect(detection.lightColor.distance(to: SyntheticBoard.greenLight) < 6)
        #expect(detection.darkColor.distance(to: SyntheticBoard.greenDark) < 6)
    }

    @Test func fullWidthBoardAndLandscape() throws {
        let portrait = CGRect(x: 0, y: 400, width: 800, height: 800)
        let a = try #require(BoardDetector.detect(SyntheticBoard.render(width: 800, height: 1700, board: portrait)))
        #expect(TestData.iou(a.rect, portrait) > 0.99)
        let landscape = CGRect(x: 12, y: 60, width: 700, height: 700)
        let b = try #require(BoardDetector.detect(SyntheticBoard.render(width: 1100, height: 780, board: landscape)))
        #expect(TestData.iou(b.rect, landscape) > 0.99)
    }

    @Test func rejectsImagesWithoutBoard() {
        let blank = RGBAImage(width: 400, height: 800, data: [UInt8](repeating: 60, count: 400 * 800 * 4))
        #expect(BoardDetector.detect(blank) == nil)

        // Uniform noise from fixed seeds, so a false detection can be reproduced.
        var falseBoards: [String] = []
        for seed in Self.noiseSeeds {
            guard let detection = BoardDetector.detect(Self.noise(seed: seed)) else { continue }
            falseBoards.append("seed \(seed) \(detection.rect) score \(detection.score)")
            // A board read into noise must never be confident: recognize() then reports it as
            // low confidence instead of analyzing it (`weakBoardVerificationThrows`).
            #expect(Float(detection.score) < BoardRecognizer.confidentBoardScore,
                    "noise seed \(seed): board \(detection.rect) verified at \(detection.score)")
        }
        // As of 2026-09-17 seeds 1, 6 and 12 of 12 give a small board (70 px) scored 0.31-0.33,
        // just above BoardDetector's 0.30 floor. That rate is the documented limit
        // (Packages/ChessVision/README.md); a change that makes noise verify more often costs the
        // user a "check this board" screen instead of "no board found", so it has to be a
        // deliberate edit to this ceiling rather than a silent drift.
        #expect(falseBoards.count <= Self.noiseBoardCeiling,
                "uniform noise verified as a board on \(falseBoards.count) of \(Self.noiseSeeds.count) seeds: \(falseBoards.joined(separator: "; "))")

        // Stripes and a text-like pattern are periodic but not checkerboards.
        var stripes = [UInt8](repeating: 0, count: 400 * 800 * 4)
        for y in 0..<800 {
            for x in 0..<400 {
                let v: UInt8 = (x / 25) % 2 == 0 ? 230 : 40
                let p = (y * 400 + x) * 4
                stripes[p] = v; stripes[p + 1] = v; stripes[p + 2] = v
            }
        }
        #expect(BoardDetector.detect(RGBAImage(width: 400, height: 800, data: stripes)) == nil)
    }

    static let noiseSeeds: [UInt64] = Array(1...12)
    /// How many of `noiseSeeds` may verify as a board (see `rejectsImagesWithoutBoard`).
    static let noiseBoardCeiling = 3

    /// A 300x600 image of uniform RGB noise (opaque) from a seeded generator.
    static func noise(seed: UInt64) -> RGBAImage {
        var generator = SeededGenerator(seed: seed)
        var data = [UInt8](repeating: 255, count: 300 * 600 * 4)
        for i in 0..<data.count where i % 4 != 3 { data[i] = UInt8.random(in: 0...255, using: &generator) }
        return RGBAImage(width: 300, height: 600, data: data)
    }

    @Test func recognizerThrowsBoardNotFound() throws {
        let blank = RGBAImage(width: 400, height: 800, data: [UInt8](repeating: 60, count: 400 * 800 * 4))
        let recognizer = BoardRecognizer(classifier: FixedClassifier(displayPieces: [Piece?](repeating: nil, count: 64)),
                                         readsCoordinateText: false)
        let cgImage = try #require(blank.makeCGImage())
        #expect(throws: RecognitionError.self) { try recognizer.recognize(cgImage) }
        do {
            _ = try recognizer.recognize(cgImage)
        } catch RecognitionError.boardNotFound {
            // expected
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    /// Every 10th rendered screenshot, plus the textured and low-contrast themes.
    @Test(.enabled(if: TestData.runs(TestData.hasSynthetic)))
    func syntheticScreenshotsMatchGroundTruth() throws {
        try TestData.require(TestData.hasSynthetic, "TestData/synthetic/labels.json")
        let all = try TestData.synthetic()
        let texturedThemes: Set = ["newspaper", "marble", "8_bit", "dark_wood", "walnut", "glass", "overlay", "translucent", "metal", "parchment", "graffiti"]
        let sample = all.enumerated().filter { $0.offset % 10 == 0 || texturedThemes.contains($0.element.theme) }.map(\.element)
        #expect(sample.count >= 30)
        var worst = 1.0
        for entry in sample {
            let image = try TestData.loadImage(entry.url)
            let rgba = try #require(RGBAImage(cgImage: image))
            guard let detection = BoardDetector.detect(rgba) else {
                Issue.record("\(entry.file) (\(entry.theme)): no board found")
                continue
            }
            let iou = TestData.iou(detection.rect, entry.rect)
            worst = min(worst, iou)
            #expect(iou > 0.97, "\(entry.file) (\(entry.theme)): IoU \(iou)")
            // Cell edges within 3% of a cell.
            let error = max(abs(detection.rect.minX - entry.rect.minX), abs(detection.rect.minY - entry.rect.minY),
                            abs(detection.rect.maxX - entry.rect.maxX), abs(detection.rect.maxY - entry.rect.maxY))
            #expect(Double(error) < entry.rect.width / 8 * 0.03, "\(entry.file): edge error \(error) px")
        }
        #expect(worst > 0.97)
    }

    @Test(.enabled(if: TestData.runs(TestData.hasSynthetic)))
    func boardWithPiecesRemovedFromScreenshotIsNotFound() throws {
        try TestData.require(TestData.hasSynthetic, "TestData/synthetic/labels.json")
        // Paint the board region of a real rendered screenshot with the app background: the
        // rest of the UI (player bars, clocks, captured pieces) must not be taken for a board.
        let entry = try #require(try TestData.synthetic().first)
        let rgba = try #require(RGBAImage(cgImage: try TestData.loadImage(entry.url)))
        var data = rgba.data
        for y in Int(entry.rect.minY)..<Int(entry.rect.maxY) {
            for x in Int(entry.rect.minX)..<Int(entry.rect.maxX) {
                let p = (y * rgba.width + x) * 4
                data[p] = 0x31; data[p + 1] = 0x2E; data[p + 2] = 0x2B
            }
        }
        #expect(BoardDetector.detect(RGBAImage(width: rgba.width, height: rgba.height, data: data)) == nil)
    }
}

@Suite("Board detection on constructed screens")
struct ConstructedScreenTests {
    /// Paints `rect` (clipped) with a color.
    func paint(_ data: inout [UInt8], width: Int, height: Int, _ rect: CGRect, _ color: RGB) {
        let r = rect.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !r.isNull else { return }
        for y in Int(r.minY)..<Int(r.maxY) {
            for x in Int(r.minX)..<Int(r.maxX) {
                let p = (y * width + x) * 4
                data[p] = UInt8(color.r); data[p + 1] = UInt8(color.g); data[p + 2] = UInt8(color.b)
            }
        }
    }

    @Test func boardWithAdjacentEvalBarInsideLetterbox() throws {
        // Website layout on a phone: black letterbox bars, an eval bar (white over black) touching
        // the board's left edge, and a text-like block above.
        let board = CGRect(x: 90, y: 420, width: 560, height: 560)
        var image = SyntheticBoard.render(width: 700, height: 1400, board: board)
        var data = image.data
        paint(&data, width: 700, height: 1400, CGRect(x: 0, y: 0, width: 700, height: 150), RGB(0, 0, 0))
        paint(&data, width: 700, height: 1400, CGRect(x: 0, y: 1250, width: 700, height: 150), RGB(0, 0, 0))
        paint(&data, width: 700, height: 1400, CGRect(x: 62, y: 420, width: 28, height: 250), RGB(40, 40, 40))
        paint(&data, width: 700, height: 1400, CGRect(x: 62, y: 670, width: 28, height: 310), RGB(245, 245, 245))
        for k in 0..<6 {
            paint(&data, width: 700, height: 1400, CGRect(x: 90 + k * 70, y: 330, width: 50, height: 20), RGB(200, 200, 200))
        }
        image = RGBAImage(width: 700, height: 1400, data: data)
        let detection = try #require(BoardDetector.detect(image))
        #expect(TestData.iou(detection.rect, board) > 0.98, "\(detection.rect)")
    }

    @Test func dimmedScreenKeepsBoardAndHighlights() throws {
        // A modal dims the whole screen to 45%: the board and its last-move tint are still found.
        let board = CGRect(x: 0, y: 500, width: 800, height: 800)
        let tinted: Set<Int> = [52, 36]
        let bright = SyntheticBoard.render(width: 800, height: 1700, board: board, tintedCells: tinted)
        let dimmed = RGBAImage(width: 800, height: 1700, data: bright.data.enumerated().map { index, value in
            index % 4 == 3 ? value : UInt8(Double(value) * 0.45)
        })
        let detection = try #require(BoardDetector.detect(dimmed))
        #expect(TestData.iou(detection.rect, board) > 0.98)
        let tints = HighlightDetector.analyze(detection, image: dimmed)
        #expect(Set(tints.tinted) == tinted)
    }

    @Test func boardCutOffAtTheRightEdge() throws {
        let board = CGRect(x: 40, y: 300, width: 720, height: 720)
        let image = SyntheticBoard.render(width: 725, height: 1400, board: board)
        let detection = try #require(BoardDetector.detect(image))
        #expect(TestData.iou(detection.rect, board) > 0.98, "\(detection.rect)")
    }

    @Test func iPadLandscapeBoardAtLeft() throws {
        let board = CGRect(x: 8, y: 90, width: 1000, height: 1000)
        let image = SyntheticBoard.render(width: 1640, height: 1100, board: board)
        let detection = try #require(BoardDetector.detect(image))
        #expect(TestData.iou(detection.rect, board) > 0.99)
    }
}
