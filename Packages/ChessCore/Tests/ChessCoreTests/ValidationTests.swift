import ChessCore
import Testing

@Suite("Validation")
struct ValidationTests {
    private func issues(_ fen: String) throws -> [PositionIssue] {
        try Position(fen: fen).validate()
    }

    @Test func legalPositionsHaveNoIssues() throws {
        #expect(Position.start.validate().isEmpty)
        #expect(try issues("r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1").isEmpty)
        // Being in check is fine for the side to move.
        #expect(try issues("4k3/8/8/8/8/8/8/4r2K w - - 0 1").isEmpty)
    }

    @Test func kings() throws {
        #expect(Position.empty.validate() == [.missingKing(.white), .missingKing(.black)])
        #expect(try issues("8/8/8/8/8/8/8/4K3 w - - 0 1") == [.missingKing(.black)])
        #expect(try issues("4k3/8/8/8/8/8/8/K3K3 w - - 0 1") == [.extraKings(.white)])
        #expect(try issues("k3k3/8/8/8/8/8/8/8 b - - 0 1") == [.missingKing(.white), .extraKings(.black)])
    }

    @Test func pawnsOnBackRanks() throws {
        #expect(try issues("P3k3/8/8/8/8/8/8/4K2p w - - 0 1") == [.pawnOnBackRank(Square("h1")!), .pawnOnBackRank(Square("a8")!)])
    }

    @Test func sideNotToMoveInCheck() throws {
        #expect(try issues("4k3/8/8/8/8/8/8/4R2K w - - 0 1") == [.sideNotToMoveInCheck])
        #expect(try issues("4k3/8/8/8/8/8/8/4R2K b - - 0 1").isEmpty)
    }

    @Test func tooManyPieces() throws {
        #expect(try issues("4k3/8/8/8/8/P7/PPPPPPPP/4K3 w - - 0 1") == [.tooManyPieces(.white)])
        #expect(try issues("4k3/8/8/8/NNNNNNNN/NNNNNNNN/8/4K3 w - - 0 1") == [.tooManyPieces(.white)])
        #expect(try issues("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w - - 0 1").isEmpty)
        #expect(try issues("rnbqkbnr/pppppppp/n7/8/8/8/PPPPPPPP/RNBQKBNR w - - 0 1") == [.tooManyPieces(.black)])
    }

    @Test func promotedPiecesBeyondMissingPawns() throws {
        // Boards Stockfish refuses with "Too many pieces for WHITE/BLACK": one misread piece in
        // an opening position, or hand-built extra queens and bishops.
        #expect(try issues("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNNQKBNR w KQkq - 0 1") == [.tooManyPieces(.white)])
        #expect(try issues("rnbqkbbr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1") == [.tooManyPieces(.black)])
        #expect(try issues("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKQNR w KQkq - 0 1") == [.tooManyPieces(.white)])
        #expect(try issues("rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RBBQKBNR w KQkq - 0 1") == [.tooManyPieces(.white)])
        #expect(try issues("4k3/8/8/8/8/8/PPPPPPPP/QQ2K3 w - - 0 1") == [.tooManyPieces(.white)])
        #expect(try issues("4k3/8/8/7K/8/1b6/pppppppp/8 b - - 0 1").isEmpty)
        #expect(try issues("4k3/8/8/7K/8/1bbb4/pppppppp/8 w - - 0 1") == [.tooManyPieces(.black)])
        // One promotion per missing pawn is fine, up to 8 promotions with no pawns left.
        #expect(try issues("4k3/8/8/8/8/8/PPPPPPP1/QQ2K3 w - - 0 1").isEmpty)
        #expect(try issues("4k3/8/8/8/8/8/1PPPPPP1/NNN1KN2 w - - 0 1").isEmpty)
        #expect(try issues("8/7k/8/8/8/8/QQRRBBNN/KQQQQQQQ w - - 0 1").isEmpty)
        #expect(try issues("8/7k/8/8/8/8/QQRRBBRN/KQQQQQQQ w - - 0 1") == [.tooManyPieces(.white)])
    }

    @Test func moreThanTwoCheckers() throws {
        // Stockfish's bridge refuses "More than two pieces give check."
        #expect(try issues("3rk3/8/5N2/1B6/8/8/8/4R1K1 b - - 0 1") == [.tooManyPieces(.white)])
        #expect(try issues("4k3/8/8/8/1b6/5n2/8/r3K3 w - - 0 1") == [.tooManyPieces(.black)])
        // Double check is possible and accepted.
        #expect(try issues("4k3/8/8/8/8/5n2/8/r3K3 w - - 0 1").isEmpty)
        // Three attackers of the king of the side NOT to move are `sideNotToMoveInCheck` only.
        #expect(try issues("3rk3/8/5N2/1B6/8/8/8/4R1K1 w - - 0 1") == [.sideNotToMoveInCheck])
    }

    @Test func checkmateBehindADiagonalPin() throws {
        // The queen on g4 is pinned by the bishop on e2 and cannot block on g6.
        #expect(try issues("4k3/5qr1/1PP2q2/7K/6Q1/b7/4b3/N7 w - - 1 2") == [.noLegalMoves])
    }

    @Test func noLegalMoves() throws {
        #expect(try issues("rnb1kbnr/pppp1ppp/8/4p3/6Pq/5P2/PPPPP2P/RNBQKBNR w KQkq - 1 3") == [.noLegalMoves])
        #expect(try issues("7k/5Q2/6K1/8/8/8/8/8 b - - 0 1") == [.noLegalMoves])
        // Not reported without exactly one king each.
        #expect(try issues("8/8/8/8/8/8/8/8 w - - 0 1").contains(.noLegalMoves) == false)
    }

    @Test func multipleIssuesInOrder() throws {
        let result = try issues("4k2P/8/8/8/4R3/8/8/K3K3 w - - 0 1")
        #expect(result == [.extraKings(.white), .pawnOnBackRank(Square("h8")!), .sideNotToMoveInCheck])
    }

    @Test func descriptions() {
        #expect(PositionIssue.missingKing(.white).description == "White has no king")
        #expect(PositionIssue.pawnOnBackRank(Square("a8")!).description.contains("a8"))
        #expect(PositionIssue.tooManyPieces(.black).description == "Black has too many pieces")
    }
}
