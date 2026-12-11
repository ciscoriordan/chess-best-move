import ChessCore
import CoreGraphics
import Foundation
import Testing
@testable @_spi(Testing) import ChessVision

// Support for the chessvision-eval tests (EvalGateTests, EvalMetricsTests).
//
// The scoring rules of the evaluation tool are the definitions the project's headline numbers and
// its regression gate rest on, so they are tested here rather than only exercised by running the
// tool. `EvalSources/` holds symbolic links to the tool's `Gate.swift`, `Metrics.swift` and
// `Labels.swift`, which compiles those files into this test target as well; the tool's `main.swift`
// (top-level code) stays out. Nothing is copied, so the tests always check the shipped source.

enum EvalFixture {
    /// A screen with one flat board, big enough for the detector.
    static let boardRect = CGRect(x: 40, y: 200, width: 520, height: 520)
    static let width = 600
    static let height = 1000

    static func image(tinted: Set<Int> = []) throws -> CGImage {
        try #require(SyntheticBoard.render(width: width, height: height, board: boardRect, tintedCells: tinted).makeCGImage())
    }

    /// A recognizer whose classifier reports exactly `display` (the labeled pieces), so a test
    /// varies the label, not the model.
    static func recognizer(display: [Piece?]) -> BoardRecognizer {
        BoardRecognizer(classifier: FixedClassifier(displayPieces: display), readsCoordinateText: false)
    }

    /// A label for the rendered screen. `placement` is FEN piece placement, with "?" for a square
    /// the label cannot vouch for.
    static func label(
        set: String = "fixture",
        file: String = "fixture.png",
        placement: String = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR",
        whiteAtBottom: Bool = true,
        sideToMove: PieceColor? = .white,
        lastMove: Move? = nil,
        highlighted: [Square]? = [],
        fen: String? = nil,
        coveredSquares: Set<Int> = [],
        expectsRefusal: Bool = false,
        premove: [String] = [],
        selected: String? = nil,
        hints: [String] = [],
        marked: [String] = [],
        badges: [String] = [],
        resultTinted: [String] = [],
        lastMoveTintOpacity: Double? = nil
    ) throws -> LabeledImage {
        let (board, unknown) = try LabelLoader.parsePlacement(placement, file: file)
        func indices(_ names: [String]) -> Set<Int> { Set(names.compactMap { Square($0)?.index }) }
        return LabeledImage(
            set: set, file: file, url: URL(fileURLWithPath: "/dev/null/\(file)"), boardRect: boardRect, board: board,
            unknownSquares: unknown, coveredSquares: coveredSquares, placement: placement,
            whiteAtBottom: whiteAtBottom, sideToMove: sideToMove, lastMove: lastMove, highlightedSquares: highlighted,
            premoveSquares: indices(premove), selectedSquare: selected.flatMap { Square($0)?.index },
            hintSquares: indices(hints), markedSquares: indices(marked), badgeSquares: indices(badges),
            resultTintedSquares: indices(resultTinted), lastMoveTintOpacity: lastMoveTintOpacity,
            fen: fen, theme: nil, pieceSet: nil, notes: nil, device: nil, variant: nil, expectsRefusal: expectsRefusal)
    }

    /// Runs the tool's scoring over the rendered screen. The classifier reports the labeled pieces
    /// unless `reads` gives another placement, so a test varies the label or the reading on purpose.
    static func score(_ label: LabeledImage, tinted: Set<Int> = [], reads: String? = nil) throws -> ImageResult {
        let board = try reads.map { try LabelLoader.parsePlacement($0, file: label.file).board } ?? label.board
        let display = DisplayGrid.toCells(board, whiteAtBottom: label.whiteAtBottom)
        let image = try image(tinted: tinted)
        return evaluate(label, image: image, recognizer: recognizer(display: display)).0
    }

    /// Display cells of two squares, for a rendered last-move highlight.
    static func cells(_ squares: [String], whiteAtBottom: Bool = true) -> Set<Int> {
        Set(squares.compactMap { Square($0) }.map { DisplayGrid.cell(of: $0, whiteAtBottom: whiteAtBottom) })
    }
}

/// A scored image built field by field, for the summary tests. The defaults describe a detected,
/// fully checkable image that the recognizer read correctly without a doubt.
func evalResult(
    set: String = "set",
    file: String = "image.png",
    variant: String? = nil,
    loaded: Bool = true,
    detected: Bool = true,
    iou: Double = 1,
    edgeErrorCells: Double? = 0,
    squareAccuracy: Double = 1,
    displaySquareAccuracy: Double = 1,
    placementExact: Bool = true,
    unknownSquares: [String]? = nil,
    hiddenSquares: [String]? = nil,
    expectsRefusal: Bool = false,
    orientationCorrect: Bool? = true,
    orientationConfidence: Double? = 1,
    sideToMoveLabel: String? = "w",
    sideToMoveLabelSource: String? = "label",
    sideToMoveSource: String? = "lastMoveHighlight",
    sideToMoveCorrect: Bool? = true,
    lastMoveCorrect: Bool = true,
    lastMoveCause: String? = nil,
    lastMoveCouldHappen: Bool? = nil,
    castlingFromReportedMove: String? = nil,
    castlingFromLabeledMove: String? = nil,
    enPassantFromReportedMove: String? = nil,
    enPassantFromLabeledMove: String? = nil,
    highlightCorrect: Bool? = true,
    highlightCause: String? = nil,
    themeFamily: String? = "green",
    lowConfidence: [String] = [],
    castlingCorrect: Bool? = nil,
    enPassantCorrect: Bool? = nil,
    enPassantLabel: String? = nil,
    illegalCastles: [String]? = nil,
    fenOnCorrectPosition: Bool? = nil,
    milliseconds: Double = 1
) -> ImageResult {
    let determinate = !expectsRefusal
    let checkable = determinate && (unknownSquares ?? []).isEmpty && sideToMoveLabel != nil
    let positionCorrect = checkable && placementExact && orientationCorrect == true && sideToMoveCorrect == true
    let readingCorrect = positionCorrect && lastMoveCorrect && highlightCorrect != false
    var causes: [String] = []
    if orientationCorrect != true { causes.append("orientation") }
    if !placementExact { causes.append("squares") }
    if sideToMoveCorrect == false { causes.append("sideToMove.\(sideToMoveSource ?? "unknown")") }
    if determinate && sideToMoveLabel == nil { causes.append("sideToMove.unverified") }
    if !lastMoveCorrect { causes.append("lastMove") }
    if highlightCorrect == false { causes.append("highlights") }
    if !(unknownSquares ?? []).isEmpty { causes.append("unknownSquares") }
    if expectsRefusal { causes.append("ambiguousBoards") }
    let silentlyWrong = detected && lowConfidence.isEmpty && !readingCorrect
    return ImageResult(
        set: set, file: file, theme: nil, pieceSet: nil, variant: variant, loaded: loaded, detected: detected,
        iou: detected ? iou : 0, edgeErrorCells: detected ? edgeErrorCells : nil, detectedRect: nil,
        labelRect: [0, 0, 8, 8], boardScore: nil, squareAccuracy: detected ? squareAccuracy : 0,
        displaySquareAccuracy: detected ? displaySquareAccuracy : 0, wrongSquares: detected ? (placementExact ? 0 : 1) : nil,
        placementExact: detected && placementExact, predictedPlacement: nil, labelPlacement: "8/8/8/8/8/8/8/8",
        unknownSquares: unknownSquares, hiddenSquares: hiddenSquares, expectsRefusal: expectsRefusal ? true : nil,
        determinate: determinate, checkable: checkable, orientationCorrect: detected ? orientationCorrect : false,
        orientationConfidence: detected ? orientationConfidence : nil, orientationEvidence: nil,
        coordinateTranscript: nil, sideToMoveLabel: sideToMoveLabel, sideToMoveLabelSource: sideToMoveLabelSource,
        sideToMovePredicted: "w", sideToMoveSource: detected ? sideToMoveSource : nil,
        sideToMoveCorrect: sideToMoveLabel == nil ? nil : (detected ? sideToMoveCorrect : false),
        lastMoveLabel: nil, lastMovePredicted: nil, lastMoveCorrect: detected && lastMoveCorrect,
        // The tool sets a cause on every wrong last move of a determinate image, so the default
        // keeps that true and the summary's buckets add up without every test naming one.
        lastMoveCause: !determinate ? nil
            : !detected ? ReadingCause.noBoard
            : lastMoveCorrect ? nil : (lastMoveCause ?? ReadingCause.differentSquares),
        lastMoveCouldHappen: lastMoveCouldHappen,
        castlingFromReportedMove: castlingFromReportedMove, castlingFromLabeledMove: castlingFromLabeledMove,
        enPassantFromReportedMove: enPassantFromReportedMove, enPassantFromLabeledMove: enPassantFromLabeledMove,
        highlightLabel: nil, highlightPredicted: [], highlightCorrect: detected ? highlightCorrect : false,
        highlightCause: !determinate ? nil
            : !detected ? ReadingCause.noBoard
            : highlightCorrect == false ? (highlightCause ?? ReadingCause.differentSquares) : nil,
        themeFamily: detected ? themeFamily : nil,
        lowConfidence: lowConfidence, positionCorrect: detected && positionCorrect,
        readingCorrect: detected && readingCorrect, silentlyWrong: silentlyWrong,
        silentCauses: silentlyWrong ? causes : nil,
        flaggedButCorrect: detected && !lowConfidence.isEmpty && readingCorrect,
        castlingLabel: nil, castlingPredicted: nil, castlingCorrect: castlingCorrect, enPassantLabel: enPassantLabel,
        enPassantPredicted: nil, enPassantCorrect: enPassantCorrect, fenOnCorrectPosition: fenOnCorrectPosition,
        illegalCastles: illegalCastles, fen: nil, milliseconds: milliseconds, timings: nil, failures: [])
}

/// Writes a gate file and loads it, so a test can state limits inline.
func loadGate(_ json: String, file: String = "gate.json") throws -> Gate {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("chessvision-eval-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let path = url.appendingPathComponent(file)
    try Data(json.utf8).write(to: path)
    defer { try? FileManager.default.removeItem(at: url) }
    return try Gate.load(path)
}
