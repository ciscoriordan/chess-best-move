import ChessCore
import CoreGraphics
import Foundation

// Label parsing for chessvision-eval. Packages/ChessVision/Tests/ChessVisionTests/TestSupport.swift
// (`LabelRules`) implements the same rules for the regression tests; keep the two in step:
// - placement: FEN piece placement, where "?" marks a square whose content cannot be seen;
// - real last_move: any UCI move Move(uci:) accepts (4 or 5 characters), "" for no highlight;
//   only from and to are compared;
// - castling highlighted as king start + rook start becomes the king's move when a king of the
//   matching color stands on the castled square.

/// One labeled test image from TestData/synthetic, TestData/real or a stress set.
struct LabeledImage {
    var set: String
    var file: String
    var url: URL
    /// The whole board in image pixels; it extends past the image when the board is cut off.
    var boardRect: CGRect
    /// Pieces by Square.index (from White's point of view, as in FEN). Unknown squares are nil.
    var board: [Piece?]
    /// Squares whose content the label cannot vouch for ("?" in the placement), by Square.index.
    var unknownSquares: Set<Int>
    /// Squares the label says cannot be read: mostly outside the image (`hidden_squares`) or at
    /// least half covered by something drawn over the board (`covered_squares`), by Square.index.
    /// Squares mostly outside the image are also found from `boardRect` at evaluation.
    var coveredSquares: Set<Int>
    var placement: String
    var whiteAtBottom: Bool
    var sideToMove: PieceColor?
    /// Expected last move as the king's move for castling; nil when no highlight is visible.
    var lastMove: Move?
    /// The squares the label says are tinted (synthetic: all tinted squares; real: last move).
    var highlightedSquares: [Square]?
    /// What else the label says is drawn on the board, by Square.index. None of this is scored:
    /// it is only read to say why a last move or a highlight set came out wrong (see
    /// `readingCause` in Metrics.swift), because "the recognizer chose the premove pair" and
    /// "the recognizer invented a pair" call for different work.
    var premoveSquares: Set<Int> = []
    /// The square of a piece the user has picked up (`selected_square`).
    var selectedSquare: Int?
    /// Legal-move dots (`hint_squares`).
    var hintSquares: Set<Int> = []
    /// Squares the user marked by right-click (`marked_squares`) and the endpoints of drawn
    /// arrows (`arrows`), which are colored overlays a tint reader can mistake for a highlight.
    var markedSquares: Set<Int> = []
    /// Squares a game-over or Game Review badge glyph is drawn over (`stress.badges[].square`).
    var badgeSquares: Set<Int> = []
    /// Squares a game-result badge tints besides the last move (`stress.result_tinted_squares`).
    var resultTintedSquares: Set<Int> = []
    /// Opacity of the drawn last-move tint (the fourth entry of `last_move_tint`), when the label
    /// records it: the renderer draws the same color at opacities from about 0.35 to 0.56.
    var lastMoveTintOpacity: Double?
    /// The full FEN of the labeled game state, when the label has one (synthetic `fen`). Its
    /// castling and en passant fields are compared with the recognized position.
    var fen: String?
    var theme: String?
    var pieceSet: String?
    var notes: String?
    /// Rendered device profile (synthetic sets only).
    var device: String?
    /// Stress-set variant: `variant` (make_stress_set.py, e.g. "cut_off") or `stress.variant`
    /// (training/make_stress_sets.py, e.g. "left_1").
    var variant: String?
    /// The screen shows several boards and none is the obvious one (`stress.expected` is
    /// "ambiguous"): the recognizer should find no board or raise a doubt.
    var expectsRefusal = false
    /// TestData/real format: `highlightedSquares` lists only the last-move squares, so a selected
    /// third square in the result is allowed.
    var labelsOnlyLastMoveSquares = false
}

/// A label entry that is not evaluated, with the reason.
struct ExcludedLabel: Codable {
    var file: String
    var reason: String
}

struct LabelError: Error, CustomStringConvertible {
    var file: String
    var reason: String
    var description: String { "\(file): \(reason)" }
}

enum LabelLoader {
    /// render.py / make_stress_set.py format: {"images": [...]}.
    static func synthetic(_ labelsURL: URL, setName: String = "synthetic") throws -> (images: [LabeledImage], excluded: [ExcludedLabel]) {
        let data = try Data(contentsOf: labelsURL)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = json["images"] as? [[String: Any]] else {
            throw LabelError(file: labelsURL.path, reason: "expected an object with an \"images\" array")
        }
        let folder = labelsURL.deletingLastPathComponent()
        var images: [LabeledImage] = []
        var excluded: [ExcludedLabel] = []
        for (index, entry) in entries.enumerated() {
            guard let file = entry["file"] as? String else {
                throw LabelError(file: labelsURL.path, reason: "entry \(index) has no file name")
            }
            if (entry["usable"] as? Bool) == false {
                excluded.append(ExcludedLabel(file: file, reason: "usable is false"))
                continue
            }
            let placement = try string(entry, "placement", file: file)
            let (board, unknown) = try parsePlacement(placement, file: file)
            let highlighted = (entry["last_move_highlighted"] as? Bool) ?? false
            var lastMove: Move?
            if highlighted {
                guard let squares = entry["last_move"] as? [String], squares.count == 2,
                      let from = Square(squares[0]), let to = Square(squares[1]) else {
                    throw LabelError(file: file, reason: "last_move_highlighted is true but last_move is not two squares")
                }
                lastMove = Move(from: from, to: to)
            }
            let fen = entry["fen"] as? String
            if let fen {
                guard (try? Position(fen: fen)) != nil else { throw LabelError(file: file, reason: "invalid fen \(fen)") }
            }
            let stress = entry["stress"] as? [String: Any]
            images.append(LabeledImage(
                set: setName, file: file, url: folder.appendingPathComponent(file),
                boardRect: try rect(entry["board_rect"], file: file), board: board, unknownSquares: unknown,
                coveredSquares: try squares(entry["hidden_squares"], file: file).union(squares(entry["covered_squares"], file: file)),
                placement: placement, whiteAtBottom: try bool(entry, "white_at_bottom", file: file),
                sideToMove: color(entry["side_to_move"] as? String), lastMove: lastMove,
                // The recognizer reports highlights only together with the last move they show
                // (plus a selected square); a lone selection or a premove is not reported.
                highlightedSquares: !highlighted ? [] : entry["highlighted_squares"] == nil ? nil
                    : try squares(entry["highlighted_squares"], file: file).sorted().compactMap { Square(index: $0) },
                premoveSquares: try squares(entry["premove"], file: file),
                selectedSquare: (entry["selected_square"] as? String).flatMap { Square($0)?.index },
                hintSquares: try squares(entry["hint_squares"], file: file),
                markedSquares: try markerSquares(entry["marked_squares"], file: file)
                    .union(try markerSquares(entry["arrows"], file: file)),
                badgeSquares: Set(((stress?["badges"] as? [[String: Any]]) ?? [])
                    .compactMap { ($0["square"] as? String).flatMap { Square($0)?.index } }),
                resultTintedSquares: try squares(stress?["result_tinted_squares"], file: file),
                lastMoveTintOpacity: opacity(entry["last_move_tint"]),
                fen: fen, theme: entry["theme"] as? String, pieceSet: entry["piece_set"] as? String, notes: nil,
                device: entry["device"] as? String, variant: (entry["variant"] as? String) ?? stress?["variant"] as? String,
                expectsRefusal: (stress?["expected"] as? String) == "ambiguous"
            ))
        }
        return (images, excluded)
    }

    /// TestData/real format: a top-level array. Entries whose `usable` is not true are excluded.
    static func real(_ labelsURL: URL, setName: String = "real") throws -> (images: [LabeledImage], excluded: [ExcludedLabel]) {
        let data = try Data(contentsOf: labelsURL)
        guard let entries = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw LabelError(file: labelsURL.path, reason: "expected an array of labels")
        }
        let folder = labelsURL.deletingLastPathComponent()
        var images: [LabeledImage] = []
        var excluded: [ExcludedLabel] = []
        for (index, entry) in entries.enumerated() {
            guard let file = entry["file"] as? String else {
                throw LabelError(file: labelsURL.path, reason: "entry \(index) has no file name")
            }
            guard (entry["usable"] as? Bool) == true else {
                excluded.append(ExcludedLabel(file: file, reason: "usable is not true"))
                continue
            }
            let placement = try string(entry, "placement", file: file)
            let (board, unknown) = try parsePlacement(placement, file: file)
            var lastMove: Move?
            var highlighted: [Square] = []
            let text = (entry["last_move"] as? String) ?? ""
            if !text.isEmpty {
                guard let move = Move(uci: text) else {
                    throw LabelError(file: file, reason: "last_move \"\(text)\" is not a UCI move")
                }
                highlighted = [move.from, move.to]
                lastMove = normalizeCastling(Move(from: move.from, to: move.to), board: board)
            }
            let fen = entry["fen"] as? String
            if let fen {
                guard (try? Position(fen: fen)) != nil else { throw LabelError(file: file, reason: "invalid fen \(fen)") }
            }
            images.append(LabeledImage(
                set: setName, file: file, url: folder.appendingPathComponent(file),
                boardRect: try rect(entry["board_rect"], file: file), board: board, unknownSquares: unknown,
                coveredSquares: try squares(entry["hidden_squares"], file: file).union(squares(entry["covered_squares"], file: file)),
                placement: placement, whiteAtBottom: try bool(entry, "white_at_bottom", file: file),
                sideToMove: color(entry["side_to_move"] as? String), lastMove: lastMove,
                highlightedSquares: highlighted, fen: fen, theme: nil, pieceSet: nil, notes: entry["notes"] as? String,
                device: nil, variant: nil, expectsRefusal: false, labelsOnlyLastMoveSquares: true
            ))
        }
        return (images, excluded)
    }

    /// Parses a FEN piece placement in which "?" marks an unknown square.
    static func parsePlacement(_ placement: String, file: String) throws -> (board: [Piece?], unknown: Set<Int>) {
        let ranks = placement.split(separator: "/", omittingEmptySubsequences: false)
        guard ranks.count == 8 else { throw LabelError(file: file, reason: "placement \"\(placement)\" does not have 8 ranks") }
        var board = [Piece?](repeating: nil, count: 64)
        var unknown: Set<Int> = []
        for (offset, rankText) in ranks.enumerated() {
            let rank = 7 - offset
            var fileIndex = 0
            for character in rankText {
                if let digit = character.wholeNumberValue, (1...8).contains(digit) {
                    fileIndex += digit
                } else if character == "?" {
                    if fileIndex < 8 { unknown.insert(rank * 8 + fileIndex) }
                    fileIndex += 1
                } else if let piece = Piece(validatingFENCharacter: character) {
                    if fileIndex < 8 { board[rank * 8 + fileIndex] = piece }
                    fileIndex += 1
                } else {
                    throw LabelError(file: file, reason: "placement \"\(placement)\" has the character \"\(character)\"")
                }
                if fileIndex > 8 { break }
            }
            guard fileIndex == 8 else {
                throw LabelError(file: file, reason: "placement \"\(placement)\": rank \(rank + 1) does not have 8 squares")
            }
        }
        return (board, unknown)
    }

    /// chess.com highlights castling as king start + rook start; the move is the king's.
    static func normalizeCastling(_ move: Move, board: [Piece?]) -> Move {
        for (kingStart, rookStart, kingTo, color) in [("e1", "h1", "g1", PieceColor.white), ("e1", "a1", "c1", .white),
                                                     ("e8", "h8", "g8", .black), ("e8", "a8", "c8", .black)] {
            let pair = Set([move.from.algebraic, move.to.algebraic])
            if pair == Set([kingStart, rookStart]), board[Square(kingTo)!.index] == Piece(color: color, kind: .king) {
                return Move(from: Square(kingStart)!, to: Square(kingTo)!)
            }
        }
        return move
    }

    static func rect(_ value: Any?, file: String) throws -> CGRect {
        guard let numbers = (value as? [NSNumber])?.map(\.doubleValue), numbers.count == 4,
              numbers.allSatisfy(\.isFinite), numbers[2] > 0, numbers[3] > 0 else {
            throw LabelError(file: file, reason: "board_rect must be [x, y, width, height] with a positive size")
        }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    /// Squares of `marked_squares` and `arrows`, which the renderer writes as lists whose first
    /// entries are squares: `[["c8", "orange"]]`, `[["a2", "a3", "green"]]`. Every square named in
    /// an entry counts, so both ends of an arrow are read.
    static func markerSquares(_ value: Any?, file: String) throws -> Set<Int> {
        guard let value, !(value is NSNull) else { return [] }
        guard let entries = value as? [[Any]] else {
            throw LabelError(file: file, reason: "expected a list of [square, ...] entries")
        }
        var result: Set<Int> = []
        for entry in entries {
            for name in entry.compactMap({ $0 as? String }) {
                if let square = Square(name) { result.insert(square.index) }
            }
        }
        return result
    }

    /// The opacity of a tint written as `[r, g, b, a]`.
    static func opacity(_ value: Any?) -> Double? {
        guard let numbers = (value as? [NSNumber])?.map(\.doubleValue), numbers.count == 4,
              numbers[3].isFinite else { return nil }
        return numbers[3]
    }

    static func squares(_ value: Any?, file: String) throws -> Set<Int> {
        guard let value, !(value is NSNull) else { return [] }
        guard let names = value as? [String] else { throw LabelError(file: file, reason: "expected a list of squares") }
        return Set(try names.map { name in
            guard let square = Square(name) else { throw LabelError(file: file, reason: "\"\(name)\" is not a square") }
            return square.index
        })
    }

    static func string(_ entry: [String: Any], _ key: String, file: String) throws -> String {
        guard let value = entry[key] as? String else { throw LabelError(file: file, reason: "\(key) is missing") }
        return value
    }

    static func bool(_ entry: [String: Any], _ key: String, file: String) throws -> Bool {
        guard let value = entry[key] as? Bool else { throw LabelError(file: file, reason: "\(key) is missing") }
        return value
    }

    static func color(_ value: String?) -> PieceColor? {
        switch value {
        case "w": return .white
        case "b": return .black
        default: return nil
        }
    }
}
