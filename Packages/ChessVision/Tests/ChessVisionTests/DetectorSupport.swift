import ChessCore
import CoreGraphics
import CoreML
import Foundation
@testable @_spi(Testing) import ChessVision

/// Screens drawn with Core Graphics for the detector tests: boards (optionally with inverted
/// square colors, piece discs, tints and noise), covers and transparent areas. Core Graphics fills
/// keep large images fast to build in unoptimized test builds.
struct DetectorScreen {
    let width: Int
    let height: Int
    let context: CGContext

    static let background = RGB(hex: 0x312E2B)

    init(width: Int, height: Int, background: RGB = DetectorScreen.background, transparent: Bool = false) {
        self.width = width
        self.height = height
        context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Top-left origin, as image pixel coordinates.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        if !transparent { fill(CGRect(x: 0, y: 0, width: width, height: height), background) }
    }

    func fill(_ rect: CGRect, _ color: RGB, alpha: Double = 1) {
        context.setFillColor(CGColor(srgbRed: color.r / 255, green: color.g / 255, blue: color.b / 255, alpha: alpha))
        context.fill(rect)
    }

    /// Draws a board. `inverted`: the top-left square is dark. `pieces`: display cells with a disc
    /// (dark discs in rows 0-3, light discs below). `tints`: display cells with a 50% yellow tint.
    func board(_ rect: CGRect, light: RGB = SyntheticBoard.greenLight, dark: RGB = SyntheticBoard.greenDark,
               inverted: Bool = false, pieces: Set<Int> = [], tints: Set<Int> = []) {
        let s = rect.width / 8
        for cell in 0..<64 {
            let row = cell / 8, column = cell % 8
            let isEven = (row + column) % 2 == 0
            let square = CGRect(x: rect.minX + CGFloat(column) * s, y: rect.minY + CGFloat(row) * s, width: s, height: s)
            fill(square, isEven != inverted ? light : dark)
            if tints.contains(cell) { fill(square, SyntheticBoard.highlight, alpha: 0.5) }
            if pieces.contains(cell) {
                let color = row < 4 ? RGB(40, 40, 40) : RGB(250, 250, 250)
                context.setFillColor(CGColor(srgbRed: color.r / 255, green: color.g / 255, blue: color.b / 255, alpha: 1))
                context.fillEllipse(in: square.insetBy(dx: 0.25 * s, dy: 0.25 * s))
            }
        }
    }

    /// Makes `rect` fully transparent.
    func clear(_ rect: CGRect) {
        context.clear(rect)
    }

    var cgImage: CGImage { context.makeImage()! }
    var rgba: RGBAImage { RGBAImage(cgImage: cgImage)! }

    /// Adds deterministic noise of up to `amplitude` per channel inside `rect` (a textured theme).
    static func noisy(_ image: RGBAImage, in rect: CGRect, amplitude: Int) -> RGBAImage {
        var data = image.data
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let r = rect.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        for y in Int(r.minY)..<Int(r.maxY) {
            for x in Int(r.minX)..<Int(r.maxX) {
                let p = (y * image.width + x) * 4
                for c in 0..<3 {
                    state = state &* 6364136223846793005 &+ 1442695040888963407
                    let delta = Int((state >> 33) % UInt64(2 * amplitude + 1)) - amplitude
                    data[p + c] = UInt8(max(0, min(255, Int(data[p + c]) + delta)))
                }
            }
        }
        return RGBAImage(width: image.width, height: image.height, data: data)
    }
}

/// Classifier returning a fixed probability vector for every cell.
struct ConstantClassifier: SquareClassifier {
    let probabilities: [Float]
    let inputSize = 64
    var confidenceTemperature: Double = 1
    func classify(crops: [Float]) throws -> [CellPrediction] {
        (0..<(crops.count / (3 * 64 * 64))).map { _ in CellPrediction(probabilities: probabilities) }
    }
}

enum DetectorFixtures {
    static let folder = TestData.repo.appendingPathComponent("Packages/ChessVision/Tests/Fixtures")

    /// Compiles a fixture `.mlpackage` (made by make_classifier_fixtures.py) into a temporary
    /// folder and returns the compiled model's URL.
    static func compiledModel(_ name: String) async throws -> URL {
        try await MLModel.compileModel(at: folder.appendingPathComponent("\(name).mlpackage"))
    }

    static func realImage(_ file: String) -> URL {
        TestData.repo.appendingPathComponent("TestData/real/raw/\(file)")
    }
}
