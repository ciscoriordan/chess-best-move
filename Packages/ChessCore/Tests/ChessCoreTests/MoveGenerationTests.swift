import ChessCore
import Testing

func ucis(_ fen: String) throws -> Set<String> {
    Set(try Position(fen: fen).legalMoves().map(\.uci))
}

@Suite("Legal move generation")
struct MoveGenerationTests {
    @Test func pinnedBishopCannotMove() throws {
        #expect(try ucis("4k3/4r3/8/8/8/8/4B3/4K3 w - - 0 1") == ["e1d1", "e1f1", "e1d2", "e1f2"])
    }

    @Test func pinnedRookMovesAlongPin() throws {
        #expect(try ucis("4k3/4r3/8/8/8/8/4R3/4K3 w - - 0 1")
            == ["e1d1", "e1f1", "e1d2", "e1f2", "e2e3", "e2e4", "e2e5", "e2e6", "e2e7"])
    }

    @Test func pinnedPawnCapturesPinnerOnly() throws {
        // King e1, pawn d2, black bishop c3 pins the pawn on the diagonal: dxc3 is its only move.
        let moves = try ucis("4k3/8/8/8/8/2b5/3P4/4K3 w - - 0 1")
        #expect(moves.contains("d2c3"))
        #expect(!moves.contains("d2d3") && !moves.contains("d2d4"))
    }

    /// Moves of the piece on `square` in `fen`.
    private func moves(from square: String, _ fen: String) throws -> Set<String> {
        try ucis(fen).filter { $0.hasPrefix(square) }
    }

    @Test func diagonallyPinnedQueenStaysOnTheDiagonal() throws {
        // Pinned toward the king's northwest (king e2, queen d3, bishop c4): d3d1 would land on
        // the king's southwest diagonal and expose the king.
        #expect(try moves(from: "d3", "6k1/8/8/8/2b5/3Q4/4K3/8 w - - 0 1") == ["d3c4"])
        // Pinned toward the king's northeast (king d3, queen e4, bishop f5): not e4e2.
        #expect(try moves(from: "e4", "6k1/8/8/5b2/4Q3/3K4/8/8 w - - 0 1") == ["e4f5"])
        // Black, pinned toward the king's southwest and southeast.
        #expect(try moves(from: "d6", "8/4k3/3q4/2B5/8/8/8/6K1 b - - 0 1") == ["d6c5"])
        #expect(try moves(from: "e6", "8/3k4/4q3/5B2/8/8/8/6K1 b - - 0 1") == ["e6f5"])
    }

    @Test func diagonallyPinnedRookCannotMove() throws {
        #expect(try moves(from: "d3", "6k1/8/8/8/2b5/3R4/4K3/8 w - - 0 1").isEmpty)
        #expect(try moves(from: "e4", "6k1/8/8/5b2/4R3/3K4/8/8 w - - 0 1").isEmpty)
    }

    @Test func diagonallyPinnedPawnCannotDoublePush() throws {
        // Pawn c2 pinned by the bishop on d1 against the king on b3: c2c4 would land on the
        // king's northeast diagonal.
        #expect(try moves(from: "c2", "4k3/8/8/8/8/1K6/2P5/3b4 w - - 0 1").isEmpty)
        #expect(try moves(from: "f7", "4B3/5p2/6k1/8/8/8/8/K7 b - - 0 1").isEmpty)
        #expect(try moves(from: "f2", "8/8/8/8/8/6K1/5P2/4b3 w - - 0 1").isEmpty)
        // Positions found by comparing with python-chess.
        #expect(try !ucis("r1b2k1r/p2Qqppp/p1p5/8/6Kb/8/PPP1N1PP/RNB4R w - - 5 13").contains("d7d1"))
        #expect(try !ucis("8/5b2/4k1B1/PpP5/1R6/1K6/1bP5/3b1Q2 w - b6 0 1").contains("c2c4"))
    }

    @Test func checkmateWhenTheOnlyBlockerIsDiagonallyPinned() throws {
        // Queens f7 and f6 mate the king on h5; the queen on g4 could block on g6 but is pinned
        // by the bishop on e2.
        let position = try Position(fen: "4k3/5qr1/1PP2q2/7K/6Q1/b7/4b3/N7 w - - 1 2")
        #expect(position.legalMoves().isEmpty)
        #expect(position.isCheckmate && !position.isStalemate)
    }

    @Test func doubleCheckAllowsOnlyKingMoves() throws {
        // Rook a1 and knight f3 both check; the bishop on b2 could capture the rook in a single check.
        #expect(try ucis("4k3/8/8/8/8/5n2/1B6/r3K3 w - - 0 1") == ["e1e2", "e1f2"])
    }

    @Test func singleCheckBlockOrCapture() throws {
        // Queen e7 checks down the e-file: block with the rook on e4 or the bishop on e3, or step aside.
        #expect(try ucis("4k3/4q3/8/8/R7/8/5B2/4K3 w - - 0 1") == ["e1d1", "e1d2", "e1f1", "a4e4", "f2e3"])
        // A checker that can be captured.
        #expect(try ucis("4k3/8/8/8/8/8/3q4/R3K3 w - - 0 1").contains("e1d2"))
    }

    @Test func kingCannotRetreatAlongCheckingRay() throws {
        let moves = try ucis("4k3/8/8/8/8/8/8/r3K3 w - - 0 1")
        #expect(!moves.contains("e1f1"))
        #expect(moves == ["e1d2", "e1e2", "e1f2"])
    }

    @Test func castling() throws {
        let both = try ucis("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        #expect(both.contains("e1g1") && both.contains("e1c1"))
        // Through check (f1 attacked).
        let throughCheck = try ucis("4kr2/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        #expect(!throughCheck.contains("e1g1") && throughCheck.contains("e1c1"))
        // Into check (g1 attacked).
        let intoCheck = try ucis("4k1r1/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        #expect(!intoCheck.contains("e1g1") && intoCheck.contains("e1c1"))
        // Out of check.
        let outOfCheck = try ucis("4k3/8/8/4r3/8/8/8/R3K2R w KQ - 0 1")
        #expect(!outOfCheck.contains("e1g1") && !outOfCheck.contains("e1c1"))
        // b1 attacked does not stop queenside castling; b1 occupied does.
        let b1Attacked = try ucis("1r2k3/8/8/8/8/8/8/R3K2R w KQ - 0 1")
        #expect(b1Attacked.contains("e1c1"))
        let b1Occupied = try ucis("4k3/8/8/8/8/8/8/RN2K2R w KQ - 0 1")
        #expect(!b1Occupied.contains("e1c1") && b1Occupied.contains("e1g1"))
        // No right, or right without the rook, means no castling.
        #expect(!(try ucis("r3k2r/8/8/8/8/8/8/R3K2R w Qkq - 0 1")).contains("e1g1"))
        #expect(!(try ucis("4k3/8/8/8/8/8/8/4K3 w KQ - 0 1")).contains("e1g1"))
        // Black castles too.
        let black = try ucis("r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1")
        #expect(black.contains("e8g8") && black.contains("e8c8"))
    }

    @Test func enPassant() throws {
        #expect(try ucis("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1").contains("e5d6"))
        // Horizontal pin: removing both pawns from rank 5 would expose the king to the rook.
        let pinned = try ucis("8/8/8/K2pP2r/8/8/8/7k w - d6 0 1")
        #expect(!pinned.contains("e5d6") && pinned.contains("e5e6"))
        // Diagonal pin of the capturing pawn (bishop a1, pawn e5, king h8): neither capture nor push.
        let diagonalPin = try ucis("k6K/8/8/3pP3/8/8/8/b7 w - d6 0 1")
        #expect(!diagonalPin.contains("e5d6") && !diagonalPin.contains("e5e6"))
        // En passant removes the pawn that gives check; a plain push does not.
        let resolvesCheck = try ucis("8/8/8/5k2/3pP3/8/8/4K3 b - e3 0 1")
        #expect(resolvesCheck.contains("d4e3") && !resolvesCheck.contains("d4d3"))
        // Without the en passant square the capture is not available.
        #expect(!(try ucis("4k3/8/8/3pP3/8/8/8/4K3 w - - 0 1")).contains("e5d6"))
    }

    @Test func promotions() throws {
        let position = try Position(fen: "1r5k/P7/8/8/8/8/8/7K w - - 0 1")
        let moves = Set(position.legalMoves().map(\.uci))
        #expect(moves.isSuperset(of: ["a7a8q", "a7a8r", "a7a8b", "a7a8n", "a7b8q", "a7b8r", "a7b8b", "a7b8n"]))
        #expect(!moves.contains("a7a8"))
        #expect(position.applying(Move(uci: "a7a8")!) == nil)
        let promoted = try #require(position.applying(Move(uci: "a7b8n")!))
        #expect(promoted[Square("b8")!] == Piece(color: .white, kind: .knight))
        #expect(promoted[Square("a7")!] == nil)
    }

    @Test func mateAndStalemate() throws {
        let foolsMate = try Position(fen: "rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3")
        #expect(foolsMate.isInCheck(.white) && foolsMate.legalMoves().isEmpty)
        #expect(foolsMate.isCheckmate && !foolsMate.isStalemate)
        let stalemate = try Position(fen: "7k/5Q2/6K1/8/8/8/8/8 b - - 0 1")
        #expect(!stalemate.isInCheck(.black) && stalemate.legalMoves().isEmpty)
        #expect(stalemate.isStalemate && !stalemate.isCheckmate)
        #expect(!Position.start.isInCheck(.white) && !Position.start.isInCheck(.black))
    }

    @Test func invalidPositionsDoNotCrash() throws {
        _ = Position.empty.legalMoves()
        _ = try Position(fen: "8/8/8/8/8/8/8/PPPPPPPP w - - 0 1").legalMoves()
        _ = try Position(fen: "pppppppp/8/8/8/8/8/8/8 b - - 0 1").legalMoves()
        _ = try Position(fen: "kkkkkkkk/8/8/8/8/8/8/KKKKKKKK w KQkq - 0 1").legalMoves()
        _ = try Position(fen: "4k3/8/8/8/8/8/8/4R2K w KQkq - 0 1").legalMoves()
        var short = Position.start
        short.board = Array(short.board.prefix(20))
        _ = short.legalMoves()
        _ = short.fen
        _ = short.validate()
        // A king with no enemy pieces still gets moves.
        #expect(try Position(fen: "8/8/8/8/8/8/8/4K3 w - - 0 1").legalMoves().count == 5)
    }
}
