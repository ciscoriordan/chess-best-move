import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

/// A board drawn with art outside the range the classifier was trained on must not be reported
/// confidently (owner decision of 2026-09-17). `ThemeFamiliarity` measures the board's colors and
/// its piece ink against the range the rendered training library covers; when a statistic falls
/// outside it, every square's confidence is capped below
/// `BoardRecognizer.confidentSquareProbability` and the whole board goes to Check position.
@Suite("Detector: art outside the trained range")
struct DetectorThemeFamiliarityTests {
    static func recognizer() -> BoardRecognizer {
        BoardRecognizer(classifier: FixedClassifier(displayPieces: [Piece?](repeating: nil, count: 64)),
                        readsCoordinateText: false)
    }

    static func screen(light: RGB, dark: RGB) -> DetectorScreen {
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(CGRect(x: 0, y: 400, width: 800, height: 800), light: light, dark: dark,
                     pieces: Set(0..<16).union(48..<64))
        return screen
    }

    /// The themes the training library is built around are familiar: the default green board and
    /// a low-contrast light-blue one.
    @Test func trainedThemesAreFamiliar() throws {
        for (light, dark) in [(SyntheticBoard.greenLight, SyntheticBoard.greenDark),
                              (RGB(hex: 0xEAF0F8), RGB(hex: 0xB0D1EE)),
                              (RGB(hex: 0x312E2B), RGB(hex: 0x1A1816))] {
            let screen = Self.screen(light: light, dark: dark)
            let detection = try #require(BoardDetector.detect(screen.rgba))
            #expect(ThemeFamiliarity.unfamiliar(detection, image: screen.rgba).isEmpty,
                    "\(light) / \(dark): \(ThemeFamiliarity.unfamiliar(detection, image: screen.rgba))")
        }
    }

    /// A theme with a dark top-left square is measured by luminance, not by parity, so it is not
    /// unfamiliar merely for being inverted (the `inverted_parity` stress set: 9 of 192 images
    /// before the ordering was fixed, 0 after).
    @Test func invertedSquareColorsAreStillFamiliar() throws {
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(CGRect(x: 0, y: 400, width: 800, height: 800), inverted: true,
                     pieces: Set(0..<16).union(48..<64))
        let detection = try #require(BoardDetector.detect(screen.rgba))
        #expect(detection.squareColorsInverted)
        #expect(ThemeFamiliarity.unfamiliar(detection, image: screen.rgba).isEmpty,
                "\(ThemeFamiliarity.unfamiliar(detection, image: screen.rgba))")
    }

    /// Fully saturated squares are past anything the renderer draws, so the board is reported as
    /// unreadable rather than confident.
    @Test func fullySaturatedSquaresAreUnfamiliarAndCapConfidence() throws {
        let screen = Self.screen(light: RGB(255, 0, 255), dark: RGB(0, 90, 0))
        let detection = try #require(BoardDetector.detect(screen.rgba))
        let reasons = ThemeFamiliarity.unfamiliar(detection, image: screen.rgba)
        #expect(!reasons.isEmpty)
        #expect(reasons.contains { $0.hasPrefix("light square color strength") }, "\(reasons)")

        let analysis = try Self.recognizer().analyze(screen.cgImage)
        #expect(analysis.displayConfidences.allSatisfy { $0 <= BoardReadability.unfamiliarThemeConfidence })
        #expect(analysis.doubts.contains { $0.hasPrefix("uncertain squares") }, "\(analysis.doubts)")
    }

    /// The band edges are the numbers the reference was fitted to on 2026-09-17: the extremes of
    /// the 1,020 rendered boards, widened by a tenth of each span. A refit has to move these.
    @Test func referenceHoldsTheRenderedExtremes() {
        let reference = ThemeFamiliarity.Reference.rendered
        #expect(reference.contrast.holds(28.0) && reference.contrast.holds(471.9))
        #expect(!reference.contrast.holds(600))
        #expect(reference.lightLuminance.holds(34.2) && reference.lightLuminance.holds(255))
        #expect(reference.darkLuminance.holds(15.7) && reference.darkLuminance.holds(227.3))
        #expect(reference.lightSaturation.holds(121) && !reference.lightSaturation.holds(200))
        #expect(reference.darkSaturation.holds(184) && !reference.darkSaturation.holds(240))
        #expect(reference.brightInkSaturation.holds(151) && !reference.brightInkSaturation.holds(200))
        #expect(reference.darkInkSaturation.holds(122) && !reference.darkInkSaturation.holds(160))
    }

    /// Too few pieces to measure the ink: the ink statistics are left out instead of reading as 0
    /// and flagging an ordinary endgame.
    @Test func inkStatisticsNeedEnoughPieces() throws {
        let screen = DetectorScreen(width: 800, height: 1700)
        screen.board(CGRect(x: 0, y: 400, width: 800, height: 800), pieces: [0, 63])
        let detection = try #require(BoardDetector.detect(screen.rgba))
        let statistics = ThemeFamiliarity.Statistics(detection, image: screen.rgba)
        #expect(statistics.brightInkSaturation == nil && statistics.darkInkSaturation == nil)
        #expect(ThemeFamiliarity.unfamiliar(detection, image: screen.rgba).isEmpty)
    }
}
