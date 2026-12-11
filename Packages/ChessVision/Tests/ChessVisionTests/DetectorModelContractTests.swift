import CoreML
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

/// The Core ML contract of the model that actually ships, not of a fixture. `DetectorTests`
/// checks both output layouts and both batch shapes on the two test fixtures; nothing checked
/// what `Sources/ChessVision/Model/PieceClassifier.mlmodelc` declares, so a re-export could
/// change the confidence calibration or the batch shape and every test stayed green.
@Suite("Detector: the shipped classifier's Core ML contract")
struct DetectorShippedModelContractTests {
    /// The shipped model 1.1.0 carries no `calibration_temperature`, so the recognizer uses
    /// `defaultTemperature` (0.39), the value `BoardRecognizer.confidentSquareProbability` (0.97)
    /// was tuned with. `build/round3/calibration-1.1.0.json` records what the alternatives do:
    /// the fitted 0.559 flags 8 more correctly read boards of 3,364 and catches no misread that
    /// the shipped pair misses, and a smaller temperature adds silently wrong boards. Since
    /// `training/export_coreml.py` writes the fitted temperature into the metadata from now on,
    /// the next model changes this silently unless someone has to edit this test.
    @Test(.enabled(if: TestData.runs(TestData.hasModel)))
    func shippedModelDeclaresTheContractTheRecognizerAssumes() throws {
        try TestData.require(TestData.hasModel, "the bundled Core ML model")
        let classifier = try CoreMLSquareClassifier()
        #expect(classifier.inputSize == 64)
        // A fixed batch of exactly 64 loads fastest on the Neural Engine; a flexible batch is
        // supported but changes load time, and training/export_coreml.py refuses to export one.
        #expect(classifier.batchSizes == [64], "batch sizes \(classifier.batchSizes)")
        #expect(classifier.hasHighlight, "the model has no highlight output")
        #expect(classifier.confidenceTemperature == CoreMLSquareClassifier.defaultTemperature,
                "the model carries the calibration temperature \(classifier.confidenceTemperature): re-check it against BoardRecognizer.confidentSquareProbability, then update this test")
        #expect(BoardRecognizer.confidentSquareProbability == 0.97)

        // The shape the recognizer feeds and reads back.
        let side = classifier.inputSize
        let predictions = try classifier.classify(crops: [Float](repeating: 0.5, count: 64 * 3 * side * side))
        #expect(predictions.count == 64)
        #expect(predictions.allSatisfy { $0.probabilities.count == PieceClasses.all.count })
        #expect(predictions.allSatisfy { abs($0.probabilities.reduce(0, +) - 1) < 1e-3 })
        #expect(predictions.allSatisfy { $0.highlightProbability != nil })
    }
}
