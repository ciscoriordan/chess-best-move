import ChessCore
import Testing

@Suite("Castling-rights inference")
struct CastlingInferenceTests {
    private func inferred(_ fen: String) throws -> CastlingRights {
        var position = try Position(fen: fen)
        position.inferCastlingRights()
        return position.castlingRights
    }

    @Test func startPosition() throws {
        #expect(try inferred("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w - - 0 1") == .all)
    }

    @Test func partialRights() throws {
        #expect(try inferred("r3k3/8/8/8/8/8/8/4K2R w - - 0 1") == [.whiteKingside, .blackQueenside])
        #expect(try inferred("r2k3r/8/8/8/8/8/8/R3K3 w - - 0 1") == [.whiteQueenside])
        #expect(try inferred("4k2r/8/8/8/8/8/8/R2K3R w - - 0 1") == [.blackKingside])
    }

    @Test func wrongPiecesOnHomeSquares() throws {
        // Rooks of the other color, a queen instead of a rook, a black king on e1.
        #expect(try inferred("4k2R/8/8/8/8/8/8/4K2r w - - 0 1") == [])
        #expect(try inferred("q3k3/8/8/8/8/8/8/Q3K3 w - - 0 1") == [])
        #expect(try inferred("R3K2R/8/8/8/8/8/8/r3k2r w - - 0 1") == [])
    }

    @Test func removesStaleRights() throws {
        #expect(try inferred("4k3/8/8/8/8/8/8/4K3 w KQkq - 0 1") == [])
    }

    @Test func removeInconsistentNeverGrants() throws {
        var position = try Position(fen: "r3k2r/8/8/8/8/8/8/R3K1R1 w Kq - 0 1")
        position.removeInconsistentCastlingRights()
        #expect(position.castlingRights == [.blackQueenside])
        #expect(position.inferredCastlingRights == [.whiteQueenside, .blackKingside, .blackQueenside])
    }
}

@Suite("En passant inference")
struct EnPassantInferenceTests {
    @Test func doublePushWithCapturer() throws {
        let position = try Position(fen: "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 3")
        #expect(position.enPassantSquare(lastMoveFrom: Square("e2")!, to: Square("e4")!) == Square("e3"))
        // Highlight squares in either order.
        #expect(position.enPassantSquare(lastMoveFrom: Square("e4")!, to: Square("e2")!) == Square("e3"))
        var mutable = position
        mutable.inferEnPassant(lastMoveFrom: Square("e2")!, to: Square("e4")!)
        #expect(mutable.fen == "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 3")
        #expect(mutable.legalMoves().contains(Move(uci: "d4e3")!))
    }

    @Test func blackDoublePush() throws {
        let position = try Position(fen: "4k3/8/8/3pP3/8/8/8/4K3 w - - 0 1")
        #expect(position.enPassantSquare(lastMoveFrom: Square("d7")!, to: Square("d5")!) == Square("d6"))
    }

    @Test func noCapturerMeansNoSquare() throws {
        let position = try Position(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")
        #expect(position.enPassantSquare(lastMoveFrom: Square("e2")!, to: Square("e4")!) == nil)
    }

    @Test func pinnedCapturerMeansNoSquare() throws {
        let position = try Position(fen: "8/8/8/K2pP2r/8/8/8/7k w - - 0 1")
        #expect(position.enPassantSquare(lastMoveFrom: Square("d7")!, to: Square("d5")!) == nil)
    }

    @Test func notADoublePush() throws {
        let position = try Position(fen: "4k3/8/8/3pP3/8/8/8/4K3 w - - 0 1")
        #expect(position.enPassantSquare(lastMoveFrom: Square("d6")!, to: Square("d5")!) == nil)
        #expect(position.enPassantSquare(lastMoveFrom: Square("c7")!, to: Square("d5")!) == nil)
        #expect(position.enPassantSquare(lastMoveFrom: Square("e8")!, to: Square("e7")!) == nil)
        // The side to move cannot have just pushed.
        let wrongSide = try Position(fen: "4k3/8/8/3pP3/8/8/8/4K3 b - - 0 1")
        #expect(wrongSide.enPassantSquare(lastMoveFrom: Square("d7")!, to: Square("d5")!) == nil)
        // A knight on the destination is not a pawn push.
        let knight = try Position(fen: "4k3/8/8/3nP3/8/8/8/4K3 w - - 0 1")
        #expect(knight.enPassantSquare(lastMoveFrom: Square("d7")!, to: Square("d5")!) == nil)
        // The skipped square must be empty.
        let blocked = try Position(fen: "4k3/8/3b4/3pP3/8/8/8/4K3 w - - 0 1")
        #expect(blocked.enPassantSquare(lastMoveFrom: Square("d7")!, to: Square("d5")!) == nil)
    }
}

@Suite("Applying moves")
struct ApplyTests {
    private func apply(_ fen: String, _ ucis: String...) throws -> Position {
        var position = try Position(fen: fen)
        for uci in ucis {
            let move = try #require(Move(uci: uci))
            position = try #require(position.applying(move), "\(uci) in \(position.fen)")
        }
        return position
    }

    @Test func pawnPushesAndEnPassantConvention() throws {
        #expect(try apply(FENTests.startFEN, "e2e4").fen == "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1")
        #expect(try apply(FENTests.startFEN, "e2e4", "e7e5").fen == "rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 2")
        #expect(try apply("rnbqkbnr/ppp1pppp/8/8/3p4/8/PPPPPPPP/RNBQKBNR w KQkq - 0 3", "e2e4").fen
            == "rnbqkbnr/ppp1pppp/8/8/3pP3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 3")
        #expect(try apply("4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", "e5d6").fen == "4k3/8/3P4/8/8/8/8/4K3 b - - 0 1")
    }

    @Test func castlingMovesRookAndClearsRights() throws {
        #expect(try apply("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 5 10", "e1g1").fen == "r3k2r/8/8/8/8/8/8/R4RK1 b kq - 6 10")
        #expect(try apply("r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 5 10", "e8c8").fen == "2kr3r/8/8/8/8/8/8/R3K2R w KQ - 6 11")
    }

    @Test func rookMovesAndCapturesClearRights() throws {
        #expect(try apply("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "h1h8").fen == "r3k2R/8/8/8/8/8/8/R3K3 b Qq - 0 1")
        #expect(try apply("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "a1a2").castlingRights == [.whiteKingside, .blackKingside, .blackQueenside])
        #expect(try apply("r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", "e1e2").castlingRights == [.blackKingside, .blackQueenside])
    }

    @Test func clocks() throws {
        let knights = try apply(FENTests.startFEN, "g1f3", "g8f6", "f3g1", "f6g8")
        #expect(knights.halfmoveClock == 4 && knights.fullmoveNumber == 3)
        #expect(knights.board == Position.start.board)
        #expect(try apply(FENTests.startFEN, "g1f3", "e7e5").halfmoveClock == 0)
    }

    @Test func clocksStopAtTheLargestAcceptedValues() throws {
        let atLimit = try apply("4k3/8/8/8/8/8/8/4K3 b - - 32767 100000", "e8d8")
        #expect(atLimit.halfmoveClock == 32767 && atLimit.fullmoveNumber == 100_000)
        #expect(try Position(fen: atLimit.fen) == atLimit)
    }

    @Test func hugeClocksDoNotOverflow() throws {
        // Before clamping, `make` added 1 to Int.max and trapped.
        var position = try Position(fen: "4k3/8/8/8/8/8/8/4K3 b - - 0 1")
        position.halfmoveClock = .max
        position.fullmoveNumber = .max
        let move = try #require(Move(uci: "e8d8"))
        let next = try #require(position.applying(move))
        #expect(next.halfmoveClock == 32767 && next.fullmoveNumber == 100_000)
        #expect(position.san(for: move) == "Kd8")
        #expect(position.sanLine(["e8d8", "e1e2", "d8c8"]) == ["Kd8", "Ke2", "Kc8"])
        #expect(position.move(fromSAN: "Kd8") == move)
        #expect(position.perft(3) > 0)
        #expect(position.divide(2).count == 5)

        // Legal-move generation plays en passant captures to test them.
        var enPassant = try Position(fen: "4k3/8/8/8/3Pp3/8/8/4K3 b - d3 0 1")
        enPassant.halfmoveClock = .max
        enPassant.fullmoveNumber = .max
        #expect(enPassant.legalMoves().count == 7)
        #expect(enPassant.validate().isEmpty)
    }

    @Test func illegalMovesReturnNil() {
        #expect(Position.start.applying(Move(uci: "e2e5")!) == nil)
        #expect(Position.start.applying(Move(uci: "e7e5")!) == nil)
        #expect(Position.start.applying(Move(uci: "e1g1")!) == nil)
        #expect(Position.start.applying(Move(uci: "e2e4q")!) == nil)
    }
}
