import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

/// The calibrated piece-placement model, the coordinate weighting and the orientation doubts.
@Suite("Orientation: placement model and doubts")
struct OrientationPlacementTests {
    func cells(_ fen: String, whiteAtBottom: Bool) -> [Piece?] {
        DisplayGrid.toCells(pieces(fen: fen), whiteAtBottom: whiteAtBottom)
    }

    @Test func modelIsAntisymmetricAndSilentOnEmptyBoards() {
        for fen in ["6K1/kR4P1/8/8/5Q2/8/8/8", "8/5pk1/6p1/7p/7P/6P1/5PK1/8", "r1bq1rk1/pp2bppp/2n1pn2/3p4/2PP4/2N2N2/PP2BPPP/R2QKB1R"] {
            let white = OrientationEstimator.pieceLogOdds(displayPieces: cells(fen, whiteAtBottom: true))
            let black = OrientationEstimator.pieceLogOdds(displayPieces: cells(fen, whiteAtBottom: false))
            #expect(abs(white + black) < 1e-9, "\(fen)")
        }
        #expect(OrientationEstimator.pieceLogOdds(displayPieces: [Piece?](repeating: nil, count: 64)) == 0)
        // A lone piece says nothing.
        #expect(OrientationEstimator.pieceLogOdds(displayPieces: cells("8/8/8/8/8/8/8/4K3", whiteAtBottom: true)) == 0)
        #expect(OrientationEstimator.placementBuckets.allSatisfy { $0.weights.count == OrientationEstimator.placementFeatureCount })
    }

    /// Pawns facing each other on a file show which way each side moves, whatever the ranks.
    @Test func facingPawnsDecideSparseBoards() {
        let fen = "8/8/3k4/3p4/3P4/3K4/8/8"   // kings behind their blocked pawns
        let odds = OrientationEstimator.pieceLogOdds(displayPieces: cells(fen, whiteAtBottom: true))
        #expect(odds > 1.5, "\(odds)")
        #expect(OrientationEstimator.pieceLogOdds(displayPieces: cells(fen, whiteAtBottom: false)) < -1.5)
        let features = OrientationEstimator.placementFeatures([(3, 3, Piece(color: .white, kind: .pawn)),
                                                                (4, 3, Piece(color: .black, kind: .pawn))])
        #expect(features[48] == 1 && features[49] == 0)
    }

    /// Features must match `features` in Scripts/fit_orientation_prior.py (values from that script).
    @Test func featuresMatchTheFittingScript() {
        // White: Kg1, pawns f2 g2; Black: Kg8, pawn g7, queen d5.
        let list: [(rank: Int, file: Int, piece: Piece)] = [
            (0, 6, Piece(color: .white, kind: .king)), (1, 5, Piece(color: .white, kind: .pawn)),
            (1, 6, Piece(color: .white, kind: .pawn)), (7, 6, Piece(color: .black, kind: .king)),
            (6, 6, Piece(color: .black, kind: .pawn)), (4, 3, Piece(color: .black, kind: .queen)),
        ]
        let v = OrientationEstimator.placementFeatures(list)
        #expect(v[0 * 8 + 1] == 3)          // three pawns on their own second rank
        #expect(v[5 * 8 + 0] == 2)          // two kings on their own back rank
        #expect(v[4 * 8 + 3] == 1)          // the black queen on d5 is on its own rank 4 (index 3)
        #expect(v[48] == 1 && v[49] == 0)   // g2 below g7
        #expect(v[50] == 2 && v[51] == 0)   // both kings behind their pawns
        #expect(abs(v[52] - (-1)) < 1e-12)  // White's king on rank index 0: (0 - 3.5) / 3.5
        #expect(abs(v[53] - ((0.0 + 3.0) / 2 - 3.5) / 3.5) < 1e-12)
        #expect(v[54] == 1 && v[55] == 0)   // f2 below g7
    }

    /// real_100: the coordinates were read (-6) but five promoted queens on the far rank looked
    /// like White's home rank (+6.3). Coordinates that clear must win.
    @Test func decisiveCoordinatesOutweighPlacement() {
        var evidence = OrientationEvidence()
        evidence.glyphShapes = -6
        evidence.piecePlacement = 6.3
        let (whiteAtBottom, confidence) = OrientationEstimator.decide(evidence)
        #expect(!whiteAtBottom && confidence > 0.99)
        // Weak coordinate evidence is not weighted up.
        evidence.glyphShapes = -2
        #expect(OrientationEstimator.combinedLogOdds(evidence) == evidence.total)
    }

    /// The weight on coordinate evidence rises with it instead of stepping. The same number is
    /// reported as `RecognitionResult.orientationConfidence`, and the step turned a thousandth of
    /// a unit of evidence into a jump from 0.982 to 0.99995.
    @Test func coordinateWeightRisesWithoutAStep() {
        func confidence(_ coordinates: Double) -> Float {
            var evidence = OrientationEvidence()
            evidence.glyphShapes = coordinates
            return OrientationEstimator.decide(evidence).1
        }
        let step = OrientationEstimator.decisiveCoordinateEvidence
        #expect(abs(confidence(step - 0.01) - confidence(step + 0.01)) < 0.01,
                "\(confidence(step - 0.01)) then \(confidence(step + 0.01))")
        // It still reaches its full value where coordinates are decisive, and stays there.
        var decisive = OrientationEvidence()
        decisive.glyphShapes = step
        #expect(abs(OrientationEstimator.combinedLogOdds(decisive)
                        - OrientationEstimator.decisiveCoordinateWeight * step) < 1e-9)
        decisive.glyphShapes = 3 * step
        #expect(abs(OrientationEstimator.combinedLogOdds(decisive)
                        - OrientationEstimator.decisiveCoordinateWeight * 3 * step) < 1e-9)
        // Monotone in the evidence, with no jump anywhere along the ramp.
        var previous = 0.0
        for tenth in 0...80 {
            var evidence = OrientationEvidence()
            evidence.glyphShapes = Double(tenth) / 10
            let odds = OrientationEstimator.combinedLogOdds(evidence)
            #expect(odds >= previous - 1e-12 && odds - previous < 0.9, "at \(evidence.glyphShapes): \(previous) then \(odds)")
            previous = odds
        }
    }

    @Test func doubtsWithoutCoordinates() {
        let sparse = cells("8/8/8/8/8/3q1n1k/5K2/8", whiteAtBottom: true)
        var evidence = OrientationEvidence()
        evidence.piecePlacement = 1.2
        #expect(OrientationEstimator.doubt(evidence, displayPieces: sparse) != nil)
        // Confident placement on a normal board: no doubt.
        evidence.piecePlacement = 6
        #expect(OrientationEstimator.doubt(evidence, displayPieces: sparse) == nil)
        // Coordinates that agree confirm; coordinates that disagree are a doubt.
        evidence.piecePlacement = 1.2
        evidence.glyphShapes = 3.6
        #expect(OrientationEstimator.doubt(evidence, displayPieces: sparse) == nil)
        evidence.glyphShapes = -3.6
        evidence.piecePlacement = 9
        #expect(OrientationEstimator.doubt(evidence, displayPieces: sparse)?.contains("disagree") == true)
        // The start position settles it.
        var start = OrientationEvidence()
        start.startPosition = 8
        #expect(OrientationEstimator.doubt(start, displayPieces: cells(Position.start.fen, whiteAtBottom: true)) == nil)
    }

    /// real_102: three black queens and the black king on their own back ranks read as
    /// just-promoted queens mating a king on its home rank, at confidence 0.99. Promoted material
    /// is always doubted without coordinates.
    @Test func promotedMaterialIsDoubted() {
        let display = cells("1qkq2K1/2q5/8/8/8/8/8/8", whiteAtBottom: false)
        var evidence = OrientationEvidence()
        evidence.piecePlacement = OrientationEstimator.pieceLogOdds(displayPieces: display)
        #expect(OrientationEstimator.hasPromotedMaterial(display))
        #expect(OrientationEstimator.doubt(evidence, displayPieces: display)?.contains("promoted") == true)
        #expect(!OrientationEstimator.hasPromotedMaterial(cells(Position.start.fen, whiteAtBottom: true)))
    }

    /// Real screenshots, labeled pieces: coordinates beat placement (real_100), labels outside
    /// the board are read (real_110), and a wrong sparse-board orientation is flagged (real_102).
    @Test(.enabled(if: TestData.runs(RealLabel.available)))
    func realScreenshots() throws {
        try TestData.require(RealLabel.available, "TestData/real/labels.json")
        let labels = Dictionary(uniqueKeysWithValues: try RealLabel.load().map { ($0.file, $0) })
        func analyze(_ file: String) throws -> (BoardRecognizer.Analysis, RealLabel) {
            let label = try #require(labels[file])
            let display = DisplayGrid.toCells(label.board, whiteAtBottom: label.whiteAtBottom)
            let recognizer = BoardRecognizer(classifier: FixedClassifier(displayPieces: display))
            return (try recognizer.analyze(try TestData.loadImage(label.url)), label)
        }
        let (queens, queensLabel) = try analyze("raw/real_100.jpg")
        #expect(queens.result.whiteAtBottom == queensLabel.whiteAtBottom)
        let (outside, outsideLabel) = try analyze("raw/real_110.jpeg")
        #expect(outside.result.whiteAtBottom == outsideLabel.whiteAtBottom)
        #expect(outside.result.orientationConfidence > 0.99)
        #expect(!outside.doubts.contains { $0.hasPrefix("orientation") })
        let (promoted, promotedLabel) = try analyze("raw/real_102.jpeg")
        if promoted.result.whiteAtBottom != promotedLabel.whiteAtBottom {
            #expect(promoted.doubts.contains { $0.hasPrefix("orientation") })
        }
    }
}
