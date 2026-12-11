import ChessCore
import CoreGraphics
import Foundation
@_spi(Testing) import ChessVision

// Per-image scoring and per-set summaries for chessvision-eval.
//
// Two rules hold everywhere in this file, and the tests in
// Packages/ChessVision/Tests/ChessVisionTests/EvalMetricsTests.swift pin them:
//
// 1. Every denominator is decided by the labels, never by the outcome. A regression may only move
//    a numerator. No rate is computed over "the images the recognizer already got right".
// 2. A result counts as correct only when the label can show it is correct. A label that cannot
//    vouch for the answer (an unknown square, an unknown side to move, a screen with several
//    boards and no obvious one) makes the image uncheckable: it never counts as correct, and a
//    result returned for it without a doubt counts as silently wrong.

/// A detected board whose largest edge offset from the label exceeds this many cells counts as
/// a board failure. The worst offsets seen on correct detections are about 0.02 cell; the old
/// IoU >= 0.95 criterion allowed about 0.2 cell.
let boardEdgeTolerance = 0.1

/// Why the tinted squares came out wrong, as one name per image per metric.
///
/// Almost everything still read silently wrong is a misread last move on an otherwise correct
/// board, and a set name does not say what to fix: `tints` holds both tints nobody saw and pairs
/// chosen from the wrong two squares. These names come from what the label says is drawn, so the
/// buckets name work rather than a folder. They are assigned in the order of `readingCause`, one
/// per image, and so add up to the wrong readings.
enum ReadingCause {
    /// No board was returned, so there is nothing to attribute.
    static let noBoard = "noBoard"
    /// The board was read upside down, which mirrors every square of the pair.
    static let orientationWrong = "orientationWrong"
    /// The reported squares are the premove pair the label draws.
    static let premoveChosen = "premoveChosen"
    /// The reported squares include the square of a piece the user has picked up.
    static let selectionPaired = "selectionPaired"
    /// The reported squares include a square a badge is drawn over or a game-result tint covers.
    static let badgeSquarePaired = "badgeSquarePaired"
    /// The reported squares include a legal-move dot, a right-click mark or an arrow endpoint.
    static let markerPaired = "markerPaired"
    /// Nothing is drawn on the board and a pair was reported anyway.
    static let noHighlightPresent = "noHighlightPresent"
    /// A last-move tint is drawn, nothing else is, and nothing was reported.
    static let faintTintMissed = "faintTintMissed"
    /// A last-move tint is drawn together with other tints, and nothing was reported.
    static let extraTintsHidMove = "extraTintsHidMove"
    /// The two right squares, read in the wrong direction (last move only).
    static let directionReversed = "directionReversed"
    /// A pair no piece could have played in the position the recognizer itself read
    /// (`lastMoveCouldHaveHappened`), which the rules of chess alone would have rejected.
    static let retrogradeIllegalPair = "retrogradeIllegalPair"
    /// Every drawn square was reported, and more besides.
    static let extraSquaresReported = "extraSquaresReported"
    /// Only some of the drawn squares were reported, and nothing else.
    static let missingSquares = "missingSquares"
    /// Some of the drawn squares were reported and some other squares as well. For a last-move
    /// pair this means one of the two squares is right.
    static let partlyRightSquares = "partlyRightSquares"
    /// The reported squares and the drawn ones have nothing in common.
    static let differentSquares = "differentSquares"

    /// Every name, so a breakdown can be printed in a fixed order and a bucket that is empty in
    /// one run is still a key in the next.
    static let all = [noBoard, orientationWrong, premoveChosen, selectionPaired, badgeSquarePaired,
                      markerPaired, noHighlightPresent, faintTintMissed, extraTintsHidMove,
                      directionReversed, retrogradeIllegalPair, extraSquaresReported, missingSquares,
                      partlyRightSquares, differentSquares]
}

/// Why one wrong reading of the tinted squares came out wrong.
///
/// `reported` and `drawn` are the square sets being compared (the last-move pair, or the whole
/// highlight set), and `move` is the pair the recognizer read as the last move, when it read one.
/// `board` is the placement the recognizer itself reported, because that is the evidence it had
/// when it chose the pair.
func readingCause(label: LabeledImage, detected: Bool, orientationCorrect: Bool,
                  reported: Set<Square>, drawn: Set<Square>, move: (from: Square, to: Square)?,
                  board: [Piece?]) -> String {
    guard detected else { return ReadingCause.noBoard }
    if !orientationCorrect { return ReadingCause.orientationWrong }
    let reportedIndices = Set(reported.map(\.index))
    let drawnIndices = Set(drawn.map(\.index))
    /// Squares the recognizer reported that the label does not draw as part of this reading.
    let extra = reportedIndices.subtracting(drawnIndices)
    // What the label says is drawn there decides first: these are different pieces of work.
    if !label.premoveSquares.isEmpty, reportedIndices == label.premoveSquares {
        return ReadingCause.premoveChosen
    }
    if let selected = label.selectedSquare, extra.contains(selected) { return ReadingCause.selectionPaired }
    if !extra.isDisjoint(with: label.badgeSquares.union(label.resultTintedSquares)) {
        return ReadingCause.badgeSquarePaired
    }
    if !extra.isDisjoint(with: label.hintSquares.union(label.markedSquares)) { return ReadingCause.markerPaired }
    if !extra.isDisjoint(with: label.premoveSquares) { return ReadingCause.premoveChosen }
    if drawnIndices.isEmpty { return ReadingCause.noHighlightPresent }
    if reportedIndices.isEmpty {
        // Nothing was reported although a tint is drawn: either the tint was too faint to see, or
        // the board carries other tints that the reading could not tell it from.
        let otherTints = label.premoveSquares.union(label.hintSquares).union(label.markedSquares)
            .union(label.badgeSquares).union(label.resultTintedSquares)
            .union(label.selectedSquare.map { [$0] } ?? [])
            .subtracting(drawnIndices)
        return otherTints.isEmpty ? ReadingCause.faintTintMissed : ReadingCause.extraTintsHidMove
    }
    if reportedIndices == drawnIndices {
        // The same squares: for the last move, only the direction can be wrong.
        return ReadingCause.directionReversed
    }
    if let move, !lastMoveCouldHaveHappened(from: move.from, to: move.to, board: board) {
        return ReadingCause.retrogradeIllegalPair
    }
    if drawnIndices.isSubset(of: reportedIndices) { return ReadingCause.extraSquaresReported }
    if reportedIndices.isSubset(of: drawnIndices) { return ReadingCause.missingSquares }
    return reportedIndices.isDisjoint(with: drawnIndices)
        ? ReadingCause.differentSquares : ReadingCause.partlyRightSquares
}

/// Whether the pair `from`-`to` could be the move that had just been played on `board`.
///
/// This is the evaluation's own check rather than the recognizer's, so that it judges the choice
/// instead of agreeing with it by construction: it uses only ChessCore's move generation. The move
/// is undone (the piece standing on `to` goes back to `from` and `to` is emptied) and the mover is
/// asked whether it could play from `from` to `to`. Three things the board alone cannot show are
/// each tried as a second reading:
///
/// - a capture emptied `to`, so when the quiet move is not legal the same predecessor is tried
///   with an enemy piece standing on `to` (which is also what an en passant capture needs);
/// - a promotion leaves a piece that is not a pawn on the last rank, so a pawn on `from` is tried
///   as well;
/// - castling is reported as the king's two-square move, so the rook is put back in its corner
///   and that side's castling right is granted.
///
/// It says nothing about whether the position before the move was legal in other ways (the
/// recognizer has its own test for that); a pair this rejects is one the rules of chess rule out
/// on their own.
func lastMoveCouldHaveHappened(from: Square, to: Square, board: [Piece?]) -> Bool {
    guard from != to, let moved = board[to.index], board[from.index] == nil else { return false }
    var candidates: [Position] = []
    var previous = board
    previous[to.index] = nil
    previous[from.index] = moved
    if moved.kind == .king, from.file == 4, abs(to.file - from.file) == 2, from.rank == to.rank {
        // Castling: the rook stands where the king crossed it and goes back to its corner.
        let kingside = to.file > from.file
        guard let rookStart = Square(file: kingside ? 7 : 0, rank: from.rank),
              let crossed = Square(file: kingside ? 5 : 3, rank: from.rank),
              previous[crossed.index] == Piece(color: moved.color, kind: .rook) else { return false }
        previous[crossed.index] = nil
        previous[rookStart.index] = Piece(color: moved.color, kind: .rook)
        let right: CastlingRights = moved.color == .white
            ? (kingside ? .whiteKingside : .whiteQueenside)
            : (kingside ? .blackKingside : .blackQueenside)
        candidates.append(Position(board: previous, sideToMove: moved.color, castlingRights: right))
        return candidates.contains { $0.legalMoves().contains { $0.from == from && $0.to == to } }
    }
    candidates.append(Position(board: previous, sideToMove: moved.color))
    // The capture reading: a piece the move took stood on the destination. Its kind does not
    // change whether the move is legal, except that a pawn needs one there to capture sideways.
    var captured = previous
    let onLastRank = to.rank == 0 || to.rank == 7
    captured[to.index] = Piece(color: moved.color.opposite, kind: onLastRank ? .knight : .pawn)
    candidates.append(Position(board: captured, sideToMove: moved.color))
    // The promotion reading: a pawn on the square before the last rank became this piece.
    let lastRank = moved.color == .white ? 7 : 0
    let pawnRank = moved.color == .white ? 6 : 1
    if moved.kind != .pawn, moved.kind != .king, to.rank == lastRank, from.rank == pawnRank {
        for var candidate in [previous, captured] {
            candidate[from.index] = Piece(color: moved.color, kind: .pawn)
            candidates.append(Position(board: candidate, sideToMove: moved.color))
        }
    }
    return candidates.contains { $0.legalMoves().contains { $0.from == from && $0.to == to } }
}

/// A name for the board art, from the two square colors the detector measured.
///
/// The real screenshot sets carry no theme name in their labels (the notes are free text), so a
/// per-theme breakdown of them has to be measured rather than read. The two base colors are
/// ordered by luminance, as `ThemeFamiliarity.Statistics` orders them, so a board drawn with a
/// dark square at the top left is named like any other. The name comes from the darker square,
/// which is the one a theme colors: chess.com's green board lands in `green`, its wood boards in
/// `brown`, its gray boards in `gray`.
func themeFamily(lightColor: RGB, darkColor: RGB, squareColorsInverted: Bool) -> String {
    let darker = squareColorsInverted ? lightColor : darkColor
    let channels = [darker.r, darker.g, darker.b]
    let high = channels.max() ?? 0, low = channels.min() ?? 0
    // Saturation as the largest minus the smallest channel, 0...255, the same statistic
    // ThemeFamiliarity uses. Below this a board has no theme color to name.
    guard high - low >= 24 else { return "gray" }
    var hue: Double
    if high == darker.r {
        hue = 60 * ((darker.g - darker.b) / (high - low))
    } else if high == darker.g {
        hue = 60 * (2 + (darker.b - darker.r) / (high - low))
    } else {
        hue = 60 * (4 + (darker.r - darker.g) / (high - low))
    }
    if hue < 0 { hue += 360 }
    switch hue {
    case 15..<45: return "brown"
    case 45..<70: return "olive"
    case 70..<160: return "green"
    case 160..<200: return "teal"
    case 200..<250: return "blue"
    case 250..<290: return "purple"
    case 290..<345: return "pink"
    default: return "red"
    }
}

func hexColor(_ color: RGB) -> String {
    func level(_ value: Double) -> Int { min(255, max(0, Int(value.rounded()))) }
    return String(format: "#%02X%02X%02X", level(color.r), level(color.g), level(color.b))
}

/// A cell less than this share of which lies inside the image cannot be read.
let minimumVisibleCellShare = 0.5

struct ImageResult: Codable {
    var set: String
    var file: String
    var theme: String?
    var pieceSet: String?
    var variant: String?
    /// False when the image file could not be read or decoded.
    var loaded: Bool
    var detected: Bool
    var iou: Double
    /// Largest offset of a detected board edge from the labeled edge, in cells.
    var edgeErrorCells: Double?
    var detectedRect: [Double]?
    var labelRect: [Double]
    var boardScore: Double?
    /// Share of known squares that match, in board space (orientation must be right) and in
    /// display space (ignores orientation).
    var squareAccuracy: Double
    var displaySquareAccuracy: Double
    /// Known squares wrong in display space (nil when no board was found).
    var wrongSquares: Int?
    /// Every known square is right in board space.
    var placementExact: Bool
    var predictedPlacement: String?
    var labelPlacement: String
    /// Squares the label cannot vouch for ("?" in the placement).
    var unknownSquares: [String]?
    /// Squares mostly outside the image, covered (label `hidden_squares`, `covered_squares`) or
    /// unknown. Computed from the label, so it is recorded for undetected images too.
    var hiddenSquares: [String]?
    /// Several boards and none is the obvious one: only no board or a doubt is right.
    var expectsRefusal: Bool?
    /// The label describes the board on the screen, so the recognizer's reading can be scored
    /// field by field (false only for `stress.expected: "ambiguous"`).
    var determinate: Bool
    /// The label can show whether the whole reading is right: determinate, no unknown square and a
    /// side to move that is labeled or follows from the rules of chess.
    var checkable: Bool
    var orientationCorrect: Bool?
    var orientationConfidence: Double?
    var orientationEvidence: [String: Double]?
    var coordinateTranscript: String?
    var sideToMoveLabel: String?
    /// Where the labeled side to move comes from: "label", "startPosition" (the label is the
    /// initial position, where White is the only side that can be to move), or nil when the label
    /// cannot say.
    var sideToMoveLabelSource: String?
    var sideToMovePredicted: String?
    var sideToMoveSource: String?
    var sideToMoveCorrect: Bool?
    var lastMoveLabel: String?
    var lastMovePredicted: String?
    var lastMoveCorrect: Bool
    /// Why the last move is wrong, from `ReadingCause` (nil when it is right, or the label cannot
    /// describe the board).
    var lastMoveCause: String?
    /// Whether the reported pair could have been the last move in the placement the recognizer
    /// itself read (`lastMoveCouldHaveHappened`). Nil when no pair was reported.
    var lastMoveCouldHappen: Bool?
    /// What a wrong last move costs in the FEN: the castling and en passant fields the reported
    /// placement gives with the reported last move, and with the labeled last move in its place.
    /// The placement and the side to move are the same in both (the labeled side where the label
    /// knows it), so the difference is the last move's own contribution and nothing else's.
    /// Recorded only on determinate images whose last move is wrong and whose board was returned.
    var castlingFromReportedMove: String?
    var castlingFromLabeledMove: String?
    var enPassantFromReportedMove: String?
    var enPassantFromLabeledMove: String?
    var highlightLabel: [String]?
    var highlightPredicted: [String]
    var highlightCorrect: Bool?
    /// Why the highlighted square set is wrong, from `ReadingCause`.
    var highlightCause: String?
    /// The board art, named from the two measured square colors (`themeFamily`), and those two
    /// colors as the brighter one and then the darker one, so the name can be checked against
    /// the colors it came from.
    var themeFamily: String?
    var boardColors: [String]?
    var lowConfidence: [String]
    /// Placement, orientation and side to move are right, and the label could check all three.
    var positionCorrect: Bool
    /// Everything the recognizer reports is right: the position, the last move and the highlighted
    /// squares. This is what "not silently wrong" means, because the last move sets the en passant
    /// square and subtracts castling rights.
    var readingCorrect: Bool
    /// Recognized without a low-confidence doubt although the reading is wrong or the label cannot
    /// check it: the app would analyze it without asking.
    var silentlyWrong: Bool
    /// What was wrong in a silently wrong result: orientation, squares, board, lastMove,
    /// highlights, sideToMove.<source>, sideToMove.unverified, unknownSquares, ambiguousBoards.
    var silentCauses: [String]?
    /// Flagged as low confidence although the whole reading is right.
    var flaggedButCorrect: Bool
    /// Castling and en passant fields of the recognized FEN against the label's `fen` (compared on
    /// every determinate image with a labeled FEN where a board was returned).
    var castlingLabel: String?
    var castlingPredicted: String?
    var castlingCorrect: Bool?
    var enPassantLabel: String?
    var enPassantPredicted: String?
    var enPassantCorrect: Bool?
    /// True when the FEN fields were compared on an image whose position is also correct (the
    /// residual "a screenshot does not show the move history" error).
    var fenOnCorrectPosition: Bool?
    /// Castling moves legal in the recognized FEN but not in the labeled game state.
    var illegalCastles: [String]?
    var fen: String?
    var milliseconds: Double
    var timings: [String: Double]?
    var failures: [String]
    /// Per display cell: [deviation, strength, isShade, isLabeledTinted, scale, residual, observed r g b, base r g b,
    /// model highlight probability or -1] (with --tints).
    var tints: [[Double]]?
    /// Tinted display cells (strongest first) and their tint groups.
    var tintedCells: [Int]?
    var tintGroups: [Int]?
    var tintDistances: [[Double]]?
    /// Squares where legal-move dots were found (searched only with three or more tinted cells).
    var dots: [String]?
    /// Lowest reported square probability.
    var minSquareConfidence: Double?
    /// Cells relabeled by the consistency repair, as "square from->to", and whether each change
    /// matches the label.
    var repairs: [String]?
    var repairsCorrect: Int?
}

func iouValue(_ a: CGRect, _ b: CGRect) -> Double {
    let i = a.intersection(b)
    guard !i.isNull, i.width > 0, i.height > 0 else { return 0 }
    let inter = Double(i.width * i.height)
    return inter / (Double(a.width * a.height) + Double(b.width * b.height) - inter)
}

/// Largest edge offset between two rectangles, in cells of `label`.
func edgeErrorCells(_ detected: CGRect, _ label: CGRect) -> Double {
    let offsets = [detected.minX - label.minX, detected.minY - label.minY, detected.maxX - label.maxX, detected.maxY - label.maxY]
    return Double(offsets.map { abs($0) }.max() ?? 0) / Double(label.width / 8)
}

func placementString(_ board: [Piece?]) -> String {
    String(Position(board: board).fen.split(separator: " ")[0])
}

func sourceName(_ s: SideToMoveSource) -> String {
    switch s {
    case .lastMoveHighlight: return "lastMoveHighlight"
    case .runningClock: return "runningClock"
    case .checkRule: return "checkRule"
    case .startPosition: return "startPosition"
    case .bottomPlayerDefault: return "bottomPlayerDefault"
    }
}

func algebraic(_ indices: Set<Int>) -> [String] {
    indices.sorted().compactMap { Square(index: $0)?.algebraic }
}

/// Squares (by Square.index) whose display cell lies less than half inside the image.
func squaresOutsideImage(_ label: LabeledImage, imageWidth: Int, imageHeight: Int) -> Set<Int> {
    let bounds = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
    let cell = label.boardRect.width / 8
    var hidden: Set<Int> = []
    for index in 0..<64 {
        let square = Square(index: index)!
        let displayCell = DisplayGrid.cell(of: square, whiteAtBottom: label.whiteAtBottom)
        let rect = CGRect(x: label.boardRect.minX + CGFloat(displayCell % 8) * cell,
                          y: label.boardRect.minY + CGFloat(displayCell / 8) * cell, width: cell, height: cell)
        let inside = rect.intersection(bounds)
        let share = inside.isNull ? 0 : Double(inside.width * inside.height) / Double(cell * cell)
        if share < minimumVisibleCellShare { hidden.insert(index) }
    }
    return hidden
}

/// Squares the label says nobody can read: mostly outside the image, covered, or "?" in the
/// placement. Computed from the label alone, so an undetected image has it too.
func hiddenSquares(_ label: LabeledImage, imageWidth: Int?, imageHeight: Int?) -> Set<Int> {
    var hidden = label.coveredSquares.union(label.unknownSquares)
    if let imageWidth, let imageHeight {
        hidden.formUnion(squaresOutsideImage(label, imageWidth: imageWidth, imageHeight: imageHeight))
    }
    return hidden
}

func sideName(_ color: PieceColor?) -> String? {
    color.map { $0 == .white ? "w" : "b" }
}

/// The side to move the label can vouch for, and where it comes from. A label without
/// `side_to_move` still settles the question when it is the initial position with no last move:
/// only White can be to move there. Anything else is unverifiable and never counts as correct.
func labeledSideToMove(_ label: LabeledImage) -> (side: PieceColor?, source: String?) {
    if let side = label.sideToMove { return (side, "label") }
    if label.unknownSquares.isEmpty, label.lastMove == nil, label.board == Position.start.board {
        return (.white, "startPosition")
    }
    return (nil, nil)
}

/// The result for an image that could not be scored because no recognition result exists.
func missingResult(_ label: LabeledImage, loaded: Bool, hidden: Set<Int>, milliseconds: Double,
                   failures: [String]) -> ImageResult {
    let rect = label.boardRect
    let (side, sideSource) = labeledSideToMove(label)
    let determinate = !label.expectsRefusal
    let checkable = determinate && label.unknownSquares.isEmpty && side != nil
    // A label with a FEN stays in the FEN denominator when no board was returned: those fields are
    // wrong, not unmeasured, or refusing more images would improve the castling accuracy.
    var castlingLabel: String?, enPassantLabel: String?, castlingCorrect: Bool?, enPassantCorrect: Bool?
    var fenOnCorrectPosition: Bool?
    if determinate, let fen = label.fen, let truth = try? Position(fen: fen) {
        castlingLabel = truth.castlingRights.fen
        castlingCorrect = false
        enPassantLabel = truth.enPassant?.algebraic ?? "-"
        enPassantCorrect = false
        fenOnCorrectPosition = false
    }
    return ImageResult(
        set: label.set, file: label.file, theme: label.theme, pieceSet: label.pieceSet, variant: label.variant,
        loaded: loaded, detected: false, iou: 0, edgeErrorCells: nil, detectedRect: nil,
        labelRect: [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)], boardScore: nil,
        squareAccuracy: 0, displaySquareAccuracy: 0, wrongSquares: nil, placementExact: false, predictedPlacement: nil,
        labelPlacement: label.placement, unknownSquares: label.unknownSquares.isEmpty ? nil : algebraic(label.unknownSquares),
        hiddenSquares: hidden.isEmpty ? nil : algebraic(hidden), expectsRefusal: label.expectsRefusal ? true : nil,
        determinate: determinate, checkable: checkable,
        orientationCorrect: false, orientationConfidence: nil, orientationEvidence: nil,
        coordinateTranscript: nil, sideToMoveLabel: sideName(side), sideToMoveLabelSource: sideSource,
        sideToMovePredicted: nil, sideToMoveSource: nil, sideToMoveCorrect: side == nil ? nil : false,
        lastMoveLabel: label.lastMove?.uci, lastMovePredicted: nil, lastMoveCorrect: false,
        lastMoveCause: determinate ? ReadingCause.noBoard : nil,
        highlightLabel: label.highlightedSquares?.map(\.algebraic).sorted(), highlightPredicted: [],
        highlightCorrect: label.highlightedSquares == nil ? nil : false,
        highlightCause: determinate && label.highlightedSquares != nil ? ReadingCause.noBoard : nil,
        lowConfidence: [], positionCorrect: false,
        readingCorrect: false, silentlyWrong: false, silentCauses: nil, flaggedButCorrect: false,
        castlingLabel: castlingLabel, castlingPredicted: nil, castlingCorrect: castlingCorrect,
        enPassantLabel: enPassantLabel, enPassantPredicted: nil, enPassantCorrect: enPassantCorrect,
        fenOnCorrectPosition: fenOnCorrectPosition, illegalCastles: nil, fen: nil,
        milliseconds: milliseconds, timings: nil, failures: failures)
}

func evaluate(_ label: LabeledImage, image: CGImage, recognizer: BoardRecognizer) -> (ImageResult, BoardRecognizer.Analysis?) {
    let started = Date()
    var analysis: BoardRecognizer.Analysis?
    var failures: [String] = []
    do {
        analysis = try recognizer.analyze(image)
    } catch {
        failures.append("recognition error: \(error)")
    }
    let milliseconds = Date().timeIntervalSince(started) * 1000
    let rectArray = { (r: CGRect) in [Double(r.minX), Double(r.minY), Double(r.width), Double(r.height)] }
    // Squares nobody can read. Computed from the label and the image size, so the count is the
    // same whether or not a board was returned.
    let hidden = hiddenSquares(label, imageWidth: image.width, imageHeight: image.height)
    guard let analysis else {
        return (missingResult(label, loaded: true, hidden: hidden, milliseconds: milliseconds, failures: failures), nil)
    }
    let r = analysis.result
    let doubts = analysis.doubts
    let iou = iouValue(r.boardRect, label.boardRect)
    let edgeError = edgeErrorCells(r.boardRect, label.boardRect)
    let boardRight = edgeError <= boardEdgeTolerance
    if !boardRight { failures.append(String(format: "board edge off by %.2f cell (IoU %.3f)", edgeError, iou)) }

    // Squares: unknown squares are never scored.
    let known = (0..<64).filter { !label.unknownSquares.contains($0) }
    let squareMatches = known.filter { r.pieces[$0] == label.board[$0] }.count
    let truthCells = DisplayGrid.toCells(label.board, whiteAtBottom: label.whiteAtBottom)
    let unknownCells = Set(label.unknownSquares.map { DisplayGrid.cell(of: Square(index: $0)!, whiteAtBottom: label.whiteAtBottom) })
    let knownCells = (0..<64).filter { !unknownCells.contains($0) }
    let wrongCells = knownCells.filter { analysis.displayPieces[$0] != truthCells[$0] }
    if !wrongCells.isEmpty {
        let wrong = wrongCells.map { cell -> String in
            let sq = DisplayGrid.square(row: cell / 8, column: cell % 8, whiteAtBottom: label.whiteAtBottom)
            let predicted = analysis.displayPieces[cell].map { String($0.fenCharacter) } ?? "-"
            let truth = truthCells[cell].map { String($0.fenCharacter) } ?? "-"
            let probabilities = analysis.predictions[cell].probabilities
            // Probability of the reported label and of the labeled class.
            let detail = String(format: "(%.2f/%.2f)", analysis.displayConfidences[cell],
                                probabilities[PieceClasses.index(of: truthCells[cell])])
            return "\(sq.algebraic):\(truth)->\(predicted)\(detail)"
        }
        failures.append("squares wrong: " + wrong.joined(separator: " "))
    }
    let placementExact = squareMatches == known.count
    let orientationCorrect = r.whiteAtBottom == label.whiteAtBottom
    if !orientationCorrect { failures.append(String(format: "orientation wrong (confidence %.2f)", r.orientationConfidence)) }
    let (labeledSide, sideSource) = labeledSideToMove(label)
    var sideCorrect: Bool?
    if let side = labeledSide {
        sideCorrect = r.suggestedSideToMove == side
        if sideCorrect == false {
            failures.append("side to move wrong (\(sourceName(r.sideToMoveSource))"
                            + (sideSource == "startPosition" ? ", the label is the initial position" : "") + ")")
        }
    } else {
        failures.append("side to move \(sideName(r.suggestedSideToMove) ?? "?") "
                        + "(\(sourceName(r.sideToMoveSource))) cannot be checked: the label does not know it")
    }
    let predictedMove = r.lastMove.map { Move(from: $0.from, to: $0.to).uci }
    let lastMoveCorrect = predictedMove == label.lastMove.map { Move(from: $0.from, to: $0.to).uci }
    if !lastMoveCorrect { failures.append("last move \(predictedMove ?? "none") expected \(label.lastMove?.uci ?? "none")") }
    var highlightCorrect: Bool?
    if let expected = label.highlightedSquares {
        let predicted = Set(r.highlightedSquares)
        if !label.labelsOnlyLastMoveSquares {
            highlightCorrect = predicted == Set(expected)
        } else {
            // Real labels list only the last-move squares; a selected third square is allowed.
            highlightCorrect = expected.isEmpty
                ? predicted.isEmpty
                : Set(expected).isSubset(of: predicted) && predicted.count <= expected.count + 1
        }
        if highlightCorrect == false {
            failures.append("highlights \(r.highlightedSquares.map(\.algebraic).sorted()) expected \(expected.map(\.algebraic).sorted())")
        }
    }

    if !hidden.isEmpty && doubts.isEmpty {
        failures.append("hidden squares read without a low-confidence doubt: " + algebraic(hidden).joined(separator: " "))
    }

    if label.expectsRefusal && doubts.isEmpty {
        failures.append("several boards and none is the obvious one, but a board was returned without a doubt")
    }

    let determinate = !label.expectsRefusal
    let checkable = determinate && label.unknownSquares.isEmpty && labeledSide != nil
    let positionCorrect = checkable && placementExact && orientationCorrect && sideCorrect == true
    // The last move and the highlighted squares are part of the reading: the last move sets the
    // en passant square and subtracts castling rights, and the highlights are the evidence for it.
    let readingCorrect = positionCorrect && lastMoveCorrect && highlightCorrect != false
    var causes: [String] = []
    if !orientationCorrect { causes.append("orientation") }
    if !wrongCells.isEmpty { causes.append("squares") }
    if sideCorrect == false { causes.append("sideToMove.\(sourceName(r.sideToMoveSource))") }
    if determinate && labeledSide == nil { causes.append("sideToMove.unverified") }
    if !lastMoveCorrect { causes.append("lastMove") }
    if highlightCorrect == false { causes.append("highlights") }
    if !label.unknownSquares.isEmpty { causes.append("unknownSquares") }
    if label.expectsRefusal { causes.append("ambiguousBoards") }
    let silentlyWrong = doubts.isEmpty && !readingCorrect
    if silentlyWrong {
        if !placementExact && !causes.contains("squares") { causes.append("squares") }
        if !boardRight { causes.append("board") }
        failures.append("silently wrong (no low-confidence doubt): " + causes.joined(separator: ", "))
    }
    let flaggedButCorrect = !doubts.isEmpty && readingCorrect

    // Why the tinted squares came out wrong, and what a wrong last move costs in the FEN. One
    // cause per image per metric, decided from what the label says is drawn on the board.
    var lastMoveCause: String?, highlightCause: String?
    var lastMoveCouldHappen: Bool?
    var castlingFromReportedMove: String?, castlingFromLabeledMove: String?
    var enPassantFromReportedMove: String?, enPassantFromLabeledMove: String?
    if let move = r.lastMove {
        lastMoveCouldHappen = lastMoveCouldHaveHappened(from: move.from, to: move.to, board: r.pieces)
    }
    if determinate, !lastMoveCorrect {
        let drawn = label.lastMove.map { Set([$0.from, $0.to]) } ?? []
        let reported = r.lastMove.map { Set([$0.from, $0.to]) } ?? []
        lastMoveCause = readingCause(label: label, detected: true, orientationCorrect: orientationCorrect,
                                     reported: reported, drawn: drawn, move: r.lastMove, board: r.pieces)
        // The cost of the wrong pair. The shipped assembler is asked twice over the same reported
        // placement and the same side to move, with only the last move changed, so the difference
        // is the last move's own and nothing else's. The side to move is the labeled one where the
        // label knows it, because an en passant square exists only for the side that can take it.
        let labeledMove = label.lastMove.map { (from: $0.from, to: $0.to) }
        let side = labeledSide ?? r.suggestedSideToMove
        let withLabeled = PositionAssembler.position(pieces: r.pieces, sideToMove: side, lastMove: labeledMove)
        let withReported = PositionAssembler.position(pieces: r.pieces, sideToMove: side, lastMove: r.lastMove)
        castlingFromReportedMove = withReported.castlingRights.fen
        castlingFromLabeledMove = withLabeled.castlingRights.fen
        enPassantFromReportedMove = withReported.enPassant?.algebraic ?? "-"
        enPassantFromLabeledMove = withLabeled.enPassant?.algebraic ?? "-"
        if castlingFromReportedMove != castlingFromLabeledMove || enPassantFromReportedMove != enPassantFromLabeledMove {
            failures.append("the wrong last move changes the FEN: castling \(castlingFromLabeledMove!)"
                            + " -> \(castlingFromReportedMove!), en passant \(enPassantFromLabeledMove!)"
                            + " -> \(enPassantFromReportedMove!)")
        }
    }
    if determinate, highlightCorrect == false, let expected = label.highlightedSquares {
        highlightCause = readingCause(label: label, detected: true, orientationCorrect: orientationCorrect,
                                      reported: Set(r.highlightedSquares), drawn: Set(expected),
                                      move: r.lastMove, board: r.pieces)
    }

    // Full FEN: castling rights and en passant against the labeled game state. Compared on every
    // determinate image with a labeled FEN, so a wrong position counts as a wrong castling field
    // instead of leaving the comparison.
    var castlingLabel: String?, castlingPredicted: String?, castlingCorrect: Bool?
    var enPassantLabel: String?, enPassantPredicted: String?, enPassantCorrect: Bool?
    var illegalCastles: [String]?
    var fenOnCorrectPosition: Bool?
    let predictedPosition = r.position()
    if determinate, let fen = label.fen, let truth = try? Position(fen: fen) {
        castlingLabel = truth.castlingRights.fen
        castlingPredicted = predictedPosition.castlingRights.fen
        castlingCorrect = truth.castlingRights == predictedPosition.castlingRights
        enPassantLabel = truth.enPassant?.algebraic ?? "-"
        enPassantPredicted = predictedPosition.enPassant?.algebraic ?? "-"
        enPassantCorrect = truth.enPassant == predictedPosition.enPassant
        let truthMoves = Set(truth.legalMoves())
        illegalCastles = predictedPosition.legalMoves().filter { move in
            predictedPosition[move.from]?.kind == .king && abs(move.to.file - move.from.file) == 2 && !truthMoves.contains(move)
        }.map(\.uci).sorted()
        fenOnCorrectPosition = positionCorrect
    }

    let e = r.orientationEvidence
    let result = ImageResult(
        set: label.set, file: label.file, theme: label.theme, pieceSet: label.pieceSet, variant: label.variant,
        loaded: true, detected: true, iou: iou, edgeErrorCells: edgeError,
        detectedRect: rectArray(r.boardRect), labelRect: rectArray(label.boardRect), boardScore: Double(r.boardScore),
        squareAccuracy: known.isEmpty ? 0 : Double(squareMatches) / Double(known.count),
        displaySquareAccuracy: knownCells.isEmpty ? 0 : Double(knownCells.count - wrongCells.count) / Double(knownCells.count),
        wrongSquares: wrongCells.count, placementExact: placementExact, predictedPlacement: placementString(r.pieces),
        labelPlacement: label.placement,
        unknownSquares: label.unknownSquares.isEmpty ? nil : algebraic(label.unknownSquares),
        hiddenSquares: hidden.isEmpty ? nil : algebraic(hidden), expectsRefusal: label.expectsRefusal ? true : nil,
        determinate: determinate, checkable: checkable,
        orientationCorrect: orientationCorrect, orientationConfidence: Double(r.orientationConfidence),
        orientationEvidence: ["text": e.textRecognition, "glyphs": e.glyphShapes, "pieces": e.piecePlacement,
                              "lastMove": e.lastMove, "start": e.startPosition],
        coordinateTranscript: analysis.coordinateTranscript,
        sideToMoveLabel: sideName(labeledSide), sideToMoveLabelSource: sideSource,
        sideToMovePredicted: sideName(r.suggestedSideToMove),
        sideToMoveSource: sourceName(r.sideToMoveSource), sideToMoveCorrect: sideCorrect,
        lastMoveLabel: label.lastMove?.uci, lastMovePredicted: predictedMove, lastMoveCorrect: lastMoveCorrect,
        lastMoveCause: lastMoveCause, lastMoveCouldHappen: lastMoveCouldHappen,
        castlingFromReportedMove: castlingFromReportedMove, castlingFromLabeledMove: castlingFromLabeledMove,
        enPassantFromReportedMove: enPassantFromReportedMove, enPassantFromLabeledMove: enPassantFromLabeledMove,
        highlightLabel: label.highlightedSquares?.map(\.algebraic).sorted(),
        highlightPredicted: r.highlightedSquares.map(\.algebraic).sorted(), highlightCorrect: highlightCorrect,
        highlightCause: highlightCause,
        themeFamily: themeFamily(lightColor: analysis.detection.lightColor, darkColor: analysis.detection.darkColor,
                                 squareColorsInverted: analysis.detection.squareColorsInverted),
        boardColors: analysis.detection.squareColorsInverted
            ? [hexColor(analysis.detection.darkColor), hexColor(analysis.detection.lightColor)]
            : [hexColor(analysis.detection.lightColor), hexColor(analysis.detection.darkColor)],
        lowConfidence: doubts, positionCorrect: positionCorrect, readingCorrect: readingCorrect,
        silentlyWrong: silentlyWrong,
        silentCauses: silentlyWrong ? causes : nil, flaggedButCorrect: flaggedButCorrect,
        castlingLabel: castlingLabel, castlingPredicted: castlingPredicted, castlingCorrect: castlingCorrect,
        enPassantLabel: enPassantLabel, enPassantPredicted: enPassantPredicted, enPassantCorrect: enPassantCorrect,
        fenOnCorrectPosition: fenOnCorrectPosition,
        illegalCastles: illegalCastles, fen: predictedPosition.fen, milliseconds: milliseconds, timings: r.timings,
        failures: failures, tints: nil, tintedCells: analysis.tintedCells, tintGroups: analysis.tintGroups,
        tintDistances: analysis.tintDistances.map { $0.map { $0.isFinite ? ($0 * 1000).rounded() / 1000 : $0 } },
        dots: analysis.dotCells.map { DisplayGrid.square(row: $0 / 8, column: $0 % 8, whiteAtBottom: r.whiteAtBottom).algebraic }.sorted(),
        minSquareConfidence: Double(r.squareConfidences.min() ?? 0),
        repairs: analysis.repairs.map { repair in
            let square = DisplayGrid.square(row: repair.cell / 8, column: repair.cell % 8, whiteAtBottom: label.whiteAtBottom)
            return "\(square.algebraic) \(repair.from.map { String($0.fenCharacter) } ?? "-")->\(repair.to.map { String($0.fenCharacter) } ?? "-")"
        },
        repairsCorrect: analysis.repairs.filter { truthCells[$0.cell] == $0.to }.count)
    return (result, analysis)
}

// MARK: - Summaries

struct Tally: Codable {
    var images: Int
    var correct: Int
    var accuracy: Double?
    init(images: Int, correct: Int) {
        self.images = images
        self.correct = correct
        accuracy = images == 0 ? nil : Double(correct) / Double(images)
    }
}

/// Outcome counts for one group of images: a stress-set variant, or one board-art family.
struct OutcomeStats: Codable {
    var images = 0
    /// Images whose label describes the board on the screen: the denominator of `lastMoveCorrect`.
    var determinate = 0
    var notDetected = 0
    var positionCorrect = 0
    var readingCorrect = 0
    var lastMoveCorrect = 0
    /// Images whose label lists the highlighted squares: the denominator of `highlightCorrect`.
    var highlightLabeled = 0
    var highlightCorrect = 0
    var flagged = 0
    var silentlyWrong = 0
}

struct Summary: Codable {
    var set: String
    /// Images scored, including images that could not be loaded.
    var images: Int
    /// Label entries not evaluated (for example real labels whose `usable` is not true).
    var excludedLabels: Int
    /// Images whose file could not be read or decoded (each counts as a failure).
    var unloadable: Int
    var detected: Int
    /// Loaded images where recognition threw (no board found, invalid image).
    var notDetected: Int
    /// Images whose label describes the board on the screen: the denominator of every field
    /// accuracy below. It excludes only the ambiguous several-board screens.
    var determinateImages: Int
    /// Images whose label can check the whole reading (determinate, no unknown square, a side to
    /// move the label knows): the denominator of positionCorrectRate and readingCorrectRate.
    var checkableImages: Int
    var meanIoU: Double
    var shareIoUAtLeast95: Double
    var shareIoUAtLeast98: Double
    /// Largest board edge offset per detected image, in cells: mean, maximum, and the share of
    /// determinate images within `boardEdgeTolerance`.
    var meanEdgeErrorCells: Double?
    var maxEdgeErrorCells: Double?
    var shareBoardEdgesWithinTolerance: Double
    var squareAccuracy: Double
    var displaySquareAccuracy: Double
    var placementExactRate: Double
    /// Detected determinate boards by the number of known squares wrong in display space:
    /// "0", "1", "2-3", "4+".
    var boardsByWrongSquares: [String: Int]
    var orientationAccuracy: Double
    /// Orientation accuracy of detected determinate boards by reported confidence:
    /// "<0.7", "0.7-0.9", "0.9-0.99", ">=0.99".
    var orientationByConfidence: [String: Tally]
    /// Over the images whose side to move the label knows, including the initial positions where
    /// it follows from the rules of chess.
    var sideToMoveAccuracy: Double?
    var sideToMoveLabeled: Int
    /// Of those, how many take the side from the initial-position rule rather than the label.
    var sideToMoveFromStartPosition: Int
    /// Determinate images whose side to move the label cannot vouch for: never counted correct.
    var sideToMoveUnverified: Int
    /// Side-to-move accuracy of detected boards with a known side, by reported source. The
    /// denominator is the images the recognizer routed to that source, so it moves with the
    /// routing: read it next to sideToMoveAccuracy, which has a fixed denominator.
    var sideToMoveBySource: [String: Tally]
    var lastMoveAccuracy: Double
    /// Determinate images whose last move is wrong, and why (`ReadingCause`). The counts add up
    /// to `lastMoveWrong`, and every name is a key even at zero, so a gate limit on one bucket
    /// does not vanish when the bucket empties.
    var lastMoveWrong: Int
    var lastMoveByCause: [String: Int]
    /// Wrong last moves whose reported pair could not have been played in the placement the
    /// recognizer itself read (`lastMoveCouldHaveHappened`): the rules of chess alone would have
    /// rejected the pair. `OnExactPlacement` counts the ones where the placement is right as
    /// well, so the pair is the whole of the mistake; the rest are a consequence of misread
    /// pieces.
    var lastMoveRetrogradeIllegal: Int
    var lastMoveRetrogradeIllegalOnExactPlacement: Int
    /// Correct last moves the same check rejects on a correctly read placement. This is a check on
    /// the check rather than on the recognizer: a move the label says happened must be a move the
    /// rules allow, so this stays at zero.
    var lastMoveRetrogradeIllegalOnCorrect: Int
    /// What the wrong last moves cost in the FEN, over `lastMoveWrong`: how many change the en
    /// passant field, the castling field, either of the two, or neither, against the FEN the
    /// labeled last move would have produced from the same placement. `notComparable` counts the
    /// images where no board was returned, so the four add up to `lastMoveWrong`.
    var wrongLastMoveChangesEnPassant: Int
    var wrongLastMoveChangesCastling: Int
    var wrongLastMoveChangesFEN: Int
    var wrongLastMoveChangesNothing: Int
    var wrongLastMoveFENNotComparable: Int
    var highlightAccuracy: Double?
    /// Determinate images whose label lists the highlighted squares (the denominator above).
    var highlightLabeled: Int
    /// Those whose highlighted square set is wrong, and why (`ReadingCause`).
    var highlightWrong: Int
    var highlightByCause: [String: Int]
    /// Placement, orientation and side to move all right, over the checkable images.
    var positionCorrectRate: Double
    /// The position, the last move and the highlighted squares all right, over the checkable images.
    var readingCorrectRate: Double
    var lowConfidenceRate: Double
    var silentlyWrong: Int
    var silentlyWrongRate: Double
    var silentlyWrongByCause: [String: Int]
    /// The silently wrong results whose last move is wrong, split by `ReadingCause`. This is the
    /// bucket list a round aims at: `lastMoveByCause` counts every wrong last move, including the
    /// ones the recognizer already flags, while these are the ones that go through unasked.
    var silentLastMoveByCause: [String: Int]
    var flaggedButCorrect: Int
    var flaggedButCorrectRate: Double
    /// Images read correctly and returned with no doubt: what the app shows without asking anyone
    /// anything. It is the floor the gate holds, in place of a ceiling on `flaggedButCorrect`.
    ///
    /// A ceiling on the flagged-but-correct count alone reads an improvement as a regression: a
    /// recognizer that starts reading boards it used to get wrong, while still doubting them
    /// because they are unreadable by design (tiny squares, a covered board), adds one to that
    /// count for every image it gains. Measured on the round-5 classifier candidate: 22 more
    /// correct readings in the `tiny` set came with 20 more flagged-but-correct images and crossed
    /// the aggregate ceiling, which refused the candidate for getting better. What over-flagging
    /// really costs is confidence in a reading that used to need no confirmation, and that is this
    /// number: it falls by one for every correct reading that starts carrying a doubt, and does
    /// not move when a new correct reading arrives already flagged.
    var confidentlyCorrect: Int
    var confidentlyCorrectRate: Double
    /// Flagged, and the label can show the reading is wrong.
    var flaggedAndWrong: Int
    /// Flagged, and the label cannot check the reading (asking is the right outcome).
    var flaggedAndUncheckable: Int
    /// Screens with several boards and none obvious, and how many of those the recognizer either
    /// refused or flagged (the only right outcomes).
    var ambiguousImages: Int
    var ambiguousHandled: Int
    var ambiguousHandledRate: Double?
    /// Images with squares mostly outside the image, covered or unknown (counted from the labels,
    /// whether or not a board was found), how many of those were returned without a doubt, and how
    /// many were refused.
    var hiddenSquareImages: Int
    var hiddenSquaresWithoutDoubt: Int
    var hiddenSquaresNotDetected: Int
    /// Full FEN fields. The denominator is every determinate image whose label has a FEN, whether
    /// or not a board was returned, so a wrong or missing position counts as a wrong castling field.
    var fenLabeled: Int
    var castlingAccuracy: Double?
    var enPassantAccuracy: Double?
    var enPassantLabeledSquares: Int
    var illegalCastleAvailable: Int
    var illegalCastleAvailableRate: Double?
    /// The same comparison restricted to the images whose position is correct: the residual error
    /// from not seeing the move history. Informational; it shrinks when recognition gets worse.
    var fenComparedOnCorrectPositions: Int
    var castlingAccuracyOnCorrectPositions: Double?
    /// Outcomes by stress-set variant (present when the labels name variants).
    var byVariant: [String: OutcomeStats]?
    /// Outcomes by board art, named from the two square colors the detector measured
    /// (`themeFamily`). The real screenshot sets carry no theme name in their labels, so this is
    /// the only per-theme split they can have; it is measured the same way for every set, so the
    /// two are comparable. Images where no board was returned are grouped under `unmeasured`, so
    /// the families add up to `images`.
    var byThemeFamily: [String: OutcomeStats]?
    var meanMilliseconds: Double
    var p90Milliseconds: Double
    var maxMilliseconds: Double
}

/// `qualifyVariants`: key variants as "set/variant" (for a summary over several sets).
func summarize(_ set: String, _ results: [ImageResult], excludedLabels: Int, qualifyVariants: Bool = false) -> Summary {
    let n = Double(max(results.count, 1))
    func mean(_ values: [Double]) -> Double { values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count) }
    func share(_ predicate: (ImageResult) -> Bool) -> Double { Double(results.filter(predicate).count) / n }
    let detected = results.filter(\.detected)
    // Field accuracies are shares of the images whose label describes the board on the screen.
    // Both denominators come from the labels alone, so no regression can shrink them.
    let determinate = results.filter(\.determinate)
    let checkable = results.filter(\.checkable)
    let d = Double(max(determinate.count, 1))
    let c = Double(max(checkable.count, 1))
    func determinateShare(_ predicate: (ImageResult) -> Bool) -> Double {
        Double(determinate.filter(predicate).count) / d
    }
    let sides = determinate.compactMap(\.sideToMoveCorrect)
    let highlights = determinate.compactMap(\.highlightCorrect)
    let times = results.map(\.milliseconds).sorted()
    let edges = determinate.filter(\.detected).compactMap(\.edgeErrorCells)

    var byWrong = ["0": 0, "1": 0, "2-3": 0, "4+": 0]
    for result in determinate where result.detected {
        switch result.wrongSquares ?? 0 {
        case 0: byWrong["0", default: 0] += 1
        case 1: byWrong["1", default: 0] += 1
        case 2...3: byWrong["2-3", default: 0] += 1
        default: byWrong["4+", default: 0] += 1
        }
    }
    var orientationBins: [String: (Int, Int)] = [:]
    for result in determinate where result.detected {
        guard let confidence = result.orientationConfidence else { continue }
        let bin = confidence < 0.7 ? "<0.7" : confidence < 0.9 ? "0.7-0.9" : confidence < 0.99 ? "0.9-0.99" : ">=0.99"
        let (images, correct) = orientationBins[bin] ?? (0, 0)
        orientationBins[bin] = (images + 1, correct + (result.orientationCorrect == true ? 1 : 0))
    }
    var sources: [String: (Int, Int)] = [:]
    for result in determinate where result.detected {
        guard let correct = result.sideToMoveCorrect, let source = result.sideToMoveSource else { continue }
        let (images, right) = sources[source] ?? (0, 0)
        sources[source] = (images + 1, right + (correct ? 1 : 0))
    }
    var causes: [String: Int] = [:]
    for result in results where result.silentlyWrong {
        for cause in result.silentCauses ?? [] { causes[cause, default: 0] += 1 }
    }
    // Why the tinted squares came out wrong. Every name is a key even at zero, so a bucket that
    // empties does not take its gate limit with it.
    var lastMoveCauses = Dictionary(uniqueKeysWithValues: ReadingCause.all.map { ($0, 0) })
    var highlightCauses = lastMoveCauses
    var silentLastMoveCauses = lastMoveCauses
    for result in determinate {
        if let cause = result.lastMoveCause {
            lastMoveCauses[cause, default: 0] += 1
            if result.silentlyWrong { silentLastMoveCauses[cause, default: 0] += 1 }
        }
        if let cause = result.highlightCause { highlightCauses[cause, default: 0] += 1 }
    }
    let wrongLastMoves = determinate.filter { !$0.lastMoveCorrect }
    let comparable = wrongLastMoves.filter { $0.castlingFromReportedMove != nil }
    let changesCastling = comparable.filter { $0.castlingFromReportedMove != $0.castlingFromLabeledMove }
    let changesEnPassant = comparable.filter { $0.enPassantFromReportedMove != $0.enPassantFromLabeledMove }
    let changesFEN = comparable.filter {
        $0.castlingFromReportedMove != $0.castlingFromLabeledMove
            || $0.enPassantFromReportedMove != $0.enPassantFromLabeledMove
    }
    let fenLabeled = results.filter { $0.determinate && $0.castlingCorrect != nil }
    let fenCorrectPositions = fenLabeled.filter { $0.fenOnCorrectPosition == true }
    let silent = results.filter(\.silentlyWrong).count
    let flaggedCorrect = results.filter(\.flaggedButCorrect).count
    let confidentCorrect = results.filter { $0.readingCorrect && $0.lowConfidence.isEmpty }.count
    let hiddenImages = results.filter { $0.hiddenSquares != nil }
    let ambiguous = results.filter { !$0.determinate }
    func count(_ results: [ImageResult]) -> OutcomeStats {
        var stats = OutcomeStats()
        for result in results {
            stats.images += 1
            if result.loaded && !result.detected { stats.notDetected += 1 }
            if result.positionCorrect { stats.positionCorrect += 1 }
            if result.readingCorrect { stats.readingCorrect += 1 }
            if !result.lowConfidence.isEmpty { stats.flagged += 1 }
            if result.silentlyWrong { stats.silentlyWrong += 1 }
            guard result.determinate else { continue }
            stats.determinate += 1
            if result.lastMoveCorrect { stats.lastMoveCorrect += 1 }
            guard let highlightCorrect = result.highlightCorrect else { continue }
            stats.highlightLabeled += 1
            if highlightCorrect { stats.highlightCorrect += 1 }
        }
        return stats
    }
    var grouped: [String: [ImageResult]] = [:]
    for result in results {
        guard let name = result.variant else { continue }
        grouped[qualifyVariants ? "\(result.set)/\(name)" : name, default: []].append(result)
    }
    let variants = grouped.mapValues(count)
    let families = Dictionary(grouping: results) { $0.themeFamily ?? "unmeasured" }.mapValues(count)
    return Summary(
        set: set, images: results.count, excludedLabels: excludedLabels,
        unloadable: results.filter { !$0.loaded }.count, detected: detected.count,
        notDetected: results.filter { $0.loaded && !$0.detected }.count,
        determinateImages: determinate.count, checkableImages: checkable.count,
        meanIoU: mean(determinate.map(\.iou)),
        shareIoUAtLeast95: determinateShare { $0.iou >= 0.95 }, shareIoUAtLeast98: determinateShare { $0.iou >= 0.98 },
        meanEdgeErrorCells: edges.isEmpty ? nil : mean(edges), maxEdgeErrorCells: edges.max(),
        shareBoardEdgesWithinTolerance: determinateShare { ($0.edgeErrorCells ?? .infinity) <= boardEdgeTolerance },
        squareAccuracy: mean(determinate.map(\.squareAccuracy)),
        displaySquareAccuracy: mean(determinate.map(\.displaySquareAccuracy)),
        placementExactRate: determinateShare(\.placementExact), boardsByWrongSquares: byWrong,
        orientationAccuracy: determinateShare { $0.orientationCorrect == true },
        orientationByConfidence: orientationBins.mapValues { Tally(images: $0.0, correct: $0.1) },
        sideToMoveAccuracy: sides.isEmpty ? nil : Double(sides.filter { $0 }.count) / Double(sides.count),
        sideToMoveLabeled: sides.count,
        sideToMoveFromStartPosition: determinate.filter { $0.sideToMoveLabelSource == "startPosition" }.count,
        sideToMoveUnverified: determinate.filter { $0.sideToMoveLabel == nil }.count,
        sideToMoveBySource: sources.mapValues { Tally(images: $0.0, correct: $0.1) },
        lastMoveAccuracy: determinateShare(\.lastMoveCorrect),
        lastMoveWrong: wrongLastMoves.count, lastMoveByCause: lastMoveCauses,
        lastMoveRetrogradeIllegal: wrongLastMoves.filter { $0.lastMoveCouldHappen == false }.count,
        lastMoveRetrogradeIllegalOnExactPlacement: wrongLastMoves.filter {
            $0.lastMoveCouldHappen == false && $0.placementExact
        }.count,
        lastMoveRetrogradeIllegalOnCorrect: determinate.filter {
            $0.lastMoveCorrect && $0.placementExact && $0.lastMoveCouldHappen == false
        }.count,
        wrongLastMoveChangesEnPassant: changesEnPassant.count,
        wrongLastMoveChangesCastling: changesCastling.count,
        wrongLastMoveChangesFEN: changesFEN.count,
        wrongLastMoveChangesNothing: comparable.count - changesFEN.count,
        wrongLastMoveFENNotComparable: wrongLastMoves.count - comparable.count,
        highlightAccuracy: highlights.isEmpty ? nil : Double(highlights.filter { $0 }.count) / Double(highlights.count),
        highlightLabeled: highlights.count,
        highlightWrong: highlights.filter { !$0 }.count, highlightByCause: highlightCauses,
        positionCorrectRate: Double(checkable.filter(\.positionCorrect).count) / c,
        readingCorrectRate: Double(checkable.filter(\.readingCorrect).count) / c,
        lowConfidenceRate: share { !$0.lowConfidence.isEmpty },
        silentlyWrong: silent, silentlyWrongRate: Double(silent) / n, silentlyWrongByCause: causes,
        silentLastMoveByCause: silentLastMoveCauses,
        flaggedButCorrect: flaggedCorrect, flaggedButCorrectRate: Double(flaggedCorrect) / n,
        confidentlyCorrect: confidentCorrect, confidentlyCorrectRate: Double(confidentCorrect) / n,
        flaggedAndWrong: results.filter { $0.detected && !$0.lowConfidence.isEmpty && $0.checkable && !$0.readingCorrect }.count,
        flaggedAndUncheckable: results.filter { $0.detected && !$0.lowConfidence.isEmpty && !$0.checkable }.count,
        ambiguousImages: ambiguous.count,
        ambiguousHandled: ambiguous.filter { !$0.detected || !$0.lowConfidence.isEmpty }.count,
        ambiguousHandledRate: ambiguous.isEmpty
            ? nil : Double(ambiguous.filter { !$0.detected || !$0.lowConfidence.isEmpty }.count) / Double(ambiguous.count),
        hiddenSquareImages: hiddenImages.count,
        hiddenSquaresWithoutDoubt: hiddenImages.filter { $0.detected && $0.lowConfidence.isEmpty }.count,
        hiddenSquaresNotDetected: hiddenImages.filter { !$0.detected }.count,
        fenLabeled: fenLabeled.count,
        castlingAccuracy: fenLabeled.isEmpty
            ? nil : Double(fenLabeled.filter { $0.castlingCorrect == true }.count) / Double(fenLabeled.count),
        enPassantAccuracy: fenLabeled.isEmpty
            ? nil : Double(fenLabeled.filter { $0.enPassantCorrect == true }.count) / Double(fenLabeled.count),
        enPassantLabeledSquares: fenLabeled.filter { ($0.enPassantLabel ?? "-") != "-" }.count,
        illegalCastleAvailable: fenLabeled.filter { !($0.illegalCastles ?? []).isEmpty }.count,
        illegalCastleAvailableRate: fenLabeled.isEmpty
            ? nil : Double(fenLabeled.filter { !($0.illegalCastles ?? []).isEmpty }.count) / Double(fenLabeled.count),
        fenComparedOnCorrectPositions: fenCorrectPositions.count,
        castlingAccuracyOnCorrectPositions: fenCorrectPositions.isEmpty
            ? nil : Double(fenCorrectPositions.filter { $0.castlingCorrect == true }.count) / Double(fenCorrectPositions.count),
        byVariant: variants.isEmpty ? nil : variants,
        byThemeFamily: families.isEmpty ? nil : families,
        meanMilliseconds: mean(times),
        p90Milliseconds: times.isEmpty ? 0 : times[min(times.count - 1, times.count * 9 / 10)],
        maxMilliseconds: times.last ?? 0
    )
}

/// One line per variant ("" when the set has none), each ending in a newline.
func variantLines(_ s: Summary) -> String {
    guard let variants = s.byVariant else { return "" }
    return variants.sorted { $0.key < $1.key }.map { name, v in
        "  variant \(name): \(v.images) images, position correct \(v.positionCorrect), reading correct \(v.readingCorrect), last move \(v.lastMoveCorrect)/\(v.determinate), highlights \(v.highlightCorrect)/\(v.highlightLabeled), flagged \(v.flagged), not detected \(v.notDetected), silently wrong \(v.silentlyWrong)\n"
    }.joined()
}

/// Largest count first, ties by name, so two runs print their buckets in the same order.
func byCountThenName<Value>(_ entries: [String: Value], count: (Value) -> Int) -> [(key: String, value: Value)] {
    entries.sorted { left, right in
        let a = count(left.value), b = count(right.value)
        return a == b ? left.key < right.key : a > b
    }
}

/// The buckets a wrong reading fell into, largest first, leaving out the empty ones.
func causeList(_ counts: [String: Int]) -> String {
    let named = byCountThenName(counts.filter { $0.value > 0 }) { $0 }
    return named.isEmpty ? "none" : named.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
}

/// Board art families in one line, as reading correct over images.
func themeFamilyLine(_ s: Summary) -> String {
    guard let families = s.byThemeFamily, !families.isEmpty else { return "n/a" }
    return byCountThenName(families) { $0.images }
        .map { "\($0.key) \($0.value.readingCorrect)/\($0.value.images) (last move \($0.value.lastMoveCorrect)/\($0.value.determinate))" }
        .joined(separator: ", ")
}

func printSummary(_ s: Summary) {
    func pct(_ v: Double?) -> String { v.map { String(format: "%.2f%%", $0 * 100) } ?? "n/a" }
    func tallies(_ d: [String: Tally], order: [String]) -> String {
        let keys = order.filter { d[$0] != nil } + d.keys.filter { !order.contains($0) }.sorted()
        return keys.map { "\($0) \(d[$0]!.correct)/\(d[$0]!.images)" }.joined(separator: ", ")
    }
    let causes = s.silentlyWrongByCause.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
    let edges = s.maxEdgeErrorCells.map { String(format: "mean %.3f, max %.3f cell", s.meanEdgeErrorCells ?? 0, $0) } ?? "n/a"
    let ambiguous = s.ambiguousImages == 0 ? ""
        : "; several-board screens \(s.ambiguousImages), refused or flagged \(s.ambiguousHandled) (\(pct(s.ambiguousHandledRate)))"
    print("""
    [\(s.set)] images \(s.images), detected \(s.detected), not detected \(s.notDetected), unloadable \(s.unloadable), excluded labels \(s.excludedLabels)
      denominators: \(s.determinateImages) with a determinate label, \(s.checkableImages) fully checkable\(ambiguous)
      board IoU mean \(String(format: "%.4f", s.meanIoU)), >= 0.95 \(pct(s.shareIoUAtLeast95)), >= 0.98 \(pct(s.shareIoUAtLeast98)); edge error \(edges), within \(boardEdgeTolerance) cell \(pct(s.shareBoardEdgesWithinTolerance))
      square accuracy \(pct(s.squareAccuracy)) (display space \(pct(s.displaySquareAccuracy))), placement exact \(pct(s.placementExactRate)), position correct \(pct(s.positionCorrectRate)), reading correct \(pct(s.readingCorrectRate)); boards by wrong squares 0: \(s.boardsByWrongSquares["0"] ?? 0), 1: \(s.boardsByWrongSquares["1"] ?? 0), 2-3: \(s.boardsByWrongSquares["2-3"] ?? 0), 4+: \(s.boardsByWrongSquares["4+"] ?? 0)
      orientation \(pct(s.orientationAccuracy)) (by confidence: \(tallies(s.orientationByConfidence, order: ["<0.7", "0.7-0.9", "0.9-0.99", ">=0.99"])))
      side to move \(pct(s.sideToMoveAccuracy)) of \(s.sideToMoveLabeled) known (\(s.sideToMoveFromStartPosition) from the initial position, \(s.sideToMoveUnverified) unverifiable) (\(tallies(s.sideToMoveBySource, order: ["lastMoveHighlight", "runningClock", "checkRule", "startPosition", "bottomPlayerDefault"]))), last move \(pct(s.lastMoveAccuracy)), highlight sets \(pct(s.highlightAccuracy))
      last move wrong \(s.lastMoveWrong) of \(s.determinateImages) by cause: \(causeList(s.lastMoveByCause))
      highlight sets wrong \(s.highlightWrong) of \(s.highlightLabeled) by cause: \(causeList(s.highlightByCause))
      cost of the \(s.lastMoveWrong) wrong last moves: \(s.wrongLastMoveChangesFEN) change the FEN (en passant \(s.wrongLastMoveChangesEnPassant), castling \(s.wrongLastMoveChangesCastling)), \(s.wrongLastMoveChangesNothing) change neither field, \(s.wrongLastMoveFENNotComparable) had no board; \(s.lastMoveRetrogradeIllegal) chose a pair no piece could have played, \(s.lastMoveRetrogradeIllegalOnExactPlacement) of them on a placement read exactly right (rejected correct last moves: \(s.lastMoveRetrogradeIllegalOnCorrect), which must be 0)
      board art by measured square colors: \(themeFamilyLine(s))
      FEN fields over \(s.fenLabeled) images with a labeled FEN: castling rights \(pct(s.castlingAccuracy)), en passant \(pct(s.enPassantAccuracy)) (\(s.enPassantLabeledSquares) labeled squares), illegal castle available \(s.illegalCastleAvailable) (\(pct(s.illegalCastleAvailableRate))); on the \(s.fenComparedOnCorrectPositions) correct positions castling \(pct(s.castlingAccuracyOnCorrectPositions))
      low-confidence rate \(pct(s.lowConfidenceRate)): flagged and wrong \(s.flaggedAndWrong), flagged and uncheckable \(s.flaggedAndUncheckable), flagged but correct \(s.flaggedButCorrect) (\(pct(s.flaggedButCorrectRate))), correct with no doubt \(s.confidentlyCorrect) (\(pct(s.confidentlyCorrectRate)))
      SILENTLY WRONG \(pct(s.silentlyWrongRate)) (\(s.silentlyWrong))\(causes.isEmpty ? "" : ": " + causes); hidden squares on \(s.hiddenSquareImages) images, \(s.hiddenSquaresWithoutDoubt) without a doubt, \(s.hiddenSquaresNotDetected) not detected
      silently wrong with a wrong last move, by cause: \(causeList(s.silentLastMoveByCause))
    \(variantLines(s))  time per image mean \(String(format: "%.1f", s.meanMilliseconds)) ms, p90 \(String(format: "%.1f", s.p90Milliseconds)) ms, max \(String(format: "%.1f", s.maxMilliseconds)) ms
    """)
}
