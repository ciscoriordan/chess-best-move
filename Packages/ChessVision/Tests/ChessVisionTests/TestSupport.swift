import ChessCore
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable @_spi(Testing) import ChessVision

enum TestData {
    /// Repository root, found from this file's location (Packages/ChessVision/Tests/ChessVisionTests).
    static let repo: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    /// CHESSVISION_REQUIRE_TESTDATA=1: tests that need TestData or the bundled model fail when it
    /// is missing instead of skipping. Scripts and CI set it; a bare `swift test` skips them.
    static let required = ProcessInfo.processInfo.environment["CHESSVISION_REQUIRE_TESTDATA"] == "1"

    static let syntheticLabels = repo.appendingPathComponent("TestData/synthetic/labels.json")
    static var hasSynthetic: Bool { FileManager.default.fileExists(atPath: syntheticLabels.path) }
    static var hasModel: Bool { CoreMLSquareClassifier.bundledModelURL != nil }

    /// For `.enabled(if:)`: run when the data is present, or when it is required (the test then
    /// fails in `require`).
    static func runs(_ available: Bool) -> Bool { available || required }

    /// Stops the test with a failure when `available` is false (only reached when required).
    static func require(_ available: Bool, _ what: String, sourceLocation: SourceLocation = #_sourceLocation) throws {
        try #require(available, "\(what) is missing and CHESSVISION_REQUIRE_TESTDATA=1", sourceLocation: sourceLocation)
    }

    struct Synthetic {
        var file: String
        var url: URL
        var rect: CGRect
        var placement: String
        var whiteAtBottom: Bool
        var sideToMove: PieceColor?
        var theme: String
        var pieceSet: String?
        var lastMove: [String]?
        var highlighted: Bool
        /// Labeled tinted squares when the last move is highlighted (the recognizer reports only
        /// those), otherwise empty.
        var highlightedSquares: Set<Square>
        var coordinatesShown: Bool
    }

    static func synthetic() throws -> [Synthetic] {
        let data = try Data(contentsOf: syntheticLabels)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let images = try #require(json["images"] as? [[String: Any]])
        return try images.map { entry in
            let file = try #require(entry["file"] as? String)
            let r = try #require((entry["board_rect"] as? [NSNumber])?.map(\.doubleValue))
            let highlighted = (entry["last_move_highlighted"] as? Bool) ?? false
            return Synthetic(
                file: file,
                url: syntheticLabels.deletingLastPathComponent().appendingPathComponent(file),
                rect: CGRect(x: r[0], y: r[1], width: r[2], height: r[3]),
                placement: try #require(entry["placement"] as? String),
                whiteAtBottom: try #require(entry["white_at_bottom"] as? Bool),
                sideToMove: LabelRules.color(entry["side_to_move"] as? String),
                theme: (entry["theme"] as? String) ?? "",
                pieceSet: entry["piece_set"] as? String,
                lastMove: entry["last_move"] as? [String],
                highlighted: highlighted,
                highlightedSquares: highlighted ? Set(((entry["highlighted_squares"] as? [String]) ?? []).compactMap { Square($0) }) : [],
                coordinatesShown: (entry["coordinates_shown"] as? Bool) ?? false
            )
        }
    }

    static func loadImage(_ url: URL) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    static func iou(_ a: CGRect, _ b: CGRect) -> Double {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let inter = Double(i.width * i.height)
        return inter / (Double(a.width * a.height) + Double(b.width * b.height) - inter)
    }

    /// Largest offset of a detected board edge from the labeled edge, in cells of the label.
    static func edgeErrorCells(_ detected: CGRect, _ label: CGRect) -> Double {
        let offsets = [detected.minX - label.minX, detected.minY - label.minY, detected.maxX - label.maxX, detected.maxY - label.maxY]
        return Double(offsets.map { abs($0) }.max() ?? 0) / Double(label.width / 8)
    }

    /// Board edges must be within this many cells of the label (the worst correct detections are
    /// about 0.02 cell off; chessvision-eval uses the same tolerance).
    static let boardEdgeTolerance = 0.1

    /// Squares (by Square.index) whose display cell lies less than half inside the image.
    static func squaresOutsideImage(rect: CGRect, whiteAtBottom: Bool, imageWidth: Int, imageHeight: Int) -> Set<Int> {
        let bounds = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        let cell = rect.width / 8
        return Set((0..<64).filter { index in
            let displayCell = DisplayGrid.cell(of: Square(index: index)!, whiteAtBottom: whiteAtBottom)
            let cellRect = CGRect(x: rect.minX + CGFloat(displayCell % 8) * cell, y: rect.minY + CGFloat(displayCell / 8) * cell,
                                  width: cell, height: cell)
            let inside = cellRect.intersection(bounds)
            return (inside.isNull ? 0 : inside.width * inside.height) < 0.5 * cell * cell
        })
    }
}

/// Label parsing rules shared with chessvision-eval (Sources/chessvision-eval/Labels.swift, which
/// implements the same rules; keep the two in step).
enum LabelRules {
    /// A FEN piece placement in which "?" marks a square whose content cannot be seen. Returns the
    /// pieces by Square.index (unknown squares nil) and the unknown squares.
    static func parsePlacement(_ placement: String) -> (board: [Piece?], unknown: Set<Int>)? {
        let ranks = placement.split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8 else { return nil }
        var board = [Piece?](repeating: nil, count: 64)
        var unknown: Set<Int> = []
        for (offset, rankText) in ranks.enumerated() {
            let rank = 7 - offset
            var file = 0
            for character in rankText {
                guard file < 8 else { return nil }
                if let digit = character.wholeNumberValue, (1...8).contains(digit) {
                    file += digit
                } else if character == "?" {
                    unknown.insert(rank * 8 + file)
                    file += 1
                } else if let piece = Piece(validatingFENCharacter: character) {
                    board[rank * 8 + file] = piece
                    file += 1
                } else {
                    return nil
                }
            }
            guard file == 8 else { return nil }
        }
        return (board, unknown)
    }

    /// A real label's last move: any UCI move (4 or 5 characters), compared by from and to;
    /// castling highlighted as king start + rook start becomes the king's move when a king of the
    /// matching color stands on the castled square. Nil for "" (no highlight) and malformed text.
    static func lastMove(_ text: String, board: [Piece?]) -> (from: Square, to: Square)? {
        guard let move = Move(uci: text) else { return nil }
        for (kingStart, rookStart, kingTo, color) in [("e1", "h1", "g1", PieceColor.white), ("e1", "a1", "c1", .white),
                                                     ("e8", "h8", "g8", .black), ("e8", "a8", "c8", .black)]
        where Set([move.from.algebraic, move.to.algebraic]) == Set([kingStart, rookStart])
            && board[Square(kingTo)!.index] == Piece(color: color, kind: .king) {
            return (Square(kingStart)!, Square(kingTo)!)
        }
        return (move.from, move.to)
    }

    static func color(_ value: String?) -> PieceColor? {
        switch value {
        case "w": .white
        case "b": .black
        default: nil
        }
    }

    /// The side to move the label can vouch for. A label without `side_to_move` still settles it
    /// when the placement is the initial position with no last move, because only White can be to
    /// move there; anything else is unverifiable and must not be scored. Same rule as
    /// `labeledSideToMove` in Sources/chessvision-eval/Metrics.swift.
    static func knownSideToMove(_ labeled: PieceColor?, board: [Piece?], unknown: Set<Int>,
                                hasLastMove: Bool) -> PieceColor? {
        if let labeled { return labeled }
        if unknown.isEmpty, !hasLastMove, board == Position.start.board { return .white }
        return nil
    }
}

/// Checks that are allowed to fail on listed images (documented information limits and known
/// recognizer faults), so every other image must pass every check and a new miss fails with its
/// file name.
enum RegressionCheck: String, CaseIterable, Sendable {
    /// Board edges within `TestData.boardEdgeTolerance` cell of the label.
    case board
    case orientation
    /// Pieces in display space (independent of orientation).
    case displayPieces
    /// Pieces in board space (checked only when the orientation is right).
    case pieces
    case lastMove
    /// The squares the recognizer reports as highlighted.
    case highlights
    case sideToMove
    /// The FEN has no impossible-position issue (missing king, pawn on a back rank, ...).
    case legalPosition
    /// A result with squares nobody can read (outside the image or unknown) carries a doubt.
    case hiddenSquaresFlagged
}

struct KnownLimit: Sendable {
    var checks: Set<RegressionCheck>
    var reason: String
}

/// Applies `KnownLimit`s: an unlisted failing check is an issue; a listed check that passes is
/// collected and printed so the list can be pruned.
struct LimitChecker {
    let limits: [String: KnownLimit]
    private(set) var knownFailures = 0
    private(set) var nowPassing: [String] = []

    init(_ limits: [String: KnownLimit]) {
        self.limits = limits
    }

    mutating func check(_ passed: Bool, _ check: RegressionCheck, file: String, _ detail: @autoclosure () -> String,
                        sourceLocation: SourceLocation = #_sourceLocation) {
        let listed = limits[file]?.checks.contains(check) == true
        switch (passed, listed) {
        case (false, false):
            Issue.record("\(file): \(check.rawValue) wrong: \(detail())", sourceLocation: sourceLocation)
        case (false, true):
            knownFailures += 1
        case (true, true):
            nowPassing.append("\(file) \(check.rawValue)")
        case (true, false):
            break
        }
    }

    /// Prints the known limits that passed and the listed files that were not evaluated.
    func report(_ name: String, evaluatedFiles: Set<String>) {
        if !nowPassing.isEmpty {
            print("\(name): known limits that now pass (remove them from the list): \(nowPassing.joined(separator: ", "))")
        }
        let missing = limits.keys.filter { !evaluatedFiles.contains($0) }.sorted()
        if !missing.isEmpty {
            print("\(name): known limits for files that were not evaluated: \(missing.joined(separator: ", "))")
        }
    }
}

/// SplitMix64: a small seeded generator, so tests with random input are reproducible.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Classifier that returns fixed pieces for the 64 display cells.
struct FixedClassifier: SquareClassifier {
    let displayPieces: [Piece?]
    let inputSize = 64
    func classify(crops: [Float]) throws -> [CellPrediction] {
        displayPieces.map { CellPrediction.certain($0) }
    }
}

/// Classifier that returns the given predictions for the 64 display cells.
struct ScriptedClassifier: SquareClassifier {
    let predictions: [CellPrediction]
    let inputSize = 64
    func classify(crops: [Float]) throws -> [CellPrediction] { predictions }
}

/// Draws a flat chess.com-style board (no pieces) into an RGBA buffer, for detector and
/// highlight tests that must not depend on test data files.
enum SyntheticBoard {
    static let greenLight = RGB(hex: 0xEBECD0)
    static let greenDark = RGB(hex: 0x739552)
    static let background = RGB(hex: 0x312E2B)
    static let highlight = RGB(hex: 0xFFFF33)

    /// `tintedCells` are blended with `highlight`; `tints` names a color per cell for boards that
    /// carry more than one tint (a move in one color and a mark in another).
    static func render(width: Int, height: Int, board: CGRect, tintedCells: Set<Int> = [],
                       tints: [Int: RGB] = [:],
                       light: RGB = greenLight, dark: RGB = greenDark) -> RGBAImage {
        var data = [UInt8](repeating: 255, count: width * height * 4)
        let cell = board.width / 8
        for y in 0..<height {
            for x in 0..<width {
                var color = background
                let fx = (Double(x) + 0.5 - board.minX) / cell, fy = (Double(y) + 0.5 - board.minY) / cell
                if fx >= 0, fy >= 0, fx < 8, fy < 8 {
                    let column = Int(fx), row = Int(fy)
                    color = (row + column) % 2 == 0 ? light : dark
                    if let tint = tints[row * 8 + column] {
                        color = color * 0.5 + tint * 0.5
                    } else if tintedCells.contains(row * 8 + column) {
                        color = color * 0.5 + highlight * 0.5
                    }
                    // A dark disc in the middle stands in for a piece.
                    let dx = fx - Double(column) - 0.5, dy = fy - Double(row) - 0.5
                    if (row < 2 || row > 5) && dx * dx + dy * dy < 0.09 {
                        color = row < 2 ? RGB(40, 40, 40) : RGB(250, 250, 250)
                    }
                }
                let p = (y * width + x) * 4
                data[p] = UInt8(max(0, min(255, color.r.rounded())))
                data[p + 1] = UInt8(max(0, min(255, color.g.rounded())))
                data[p + 2] = UInt8(max(0, min(255, color.b.rounded())))
            }
        }
        return RGBAImage(width: width, height: height, data: data)
    }
}

func pieces(fen: String) -> [Piece?] {
    (try? Position(fen: fen.contains(" ") ? fen : fen + " w - - 0 1"))?.board ?? []
}
