import ChessCore
import Testing

struct SANCase: Sendable, CustomTestStringConvertible {
    let fen: String
    let uci: String
    let san: String
    let note: String

    var testDescription: String { "\(note): \(uci) -> \(san)" }
}

private let sanCases: [SANCase] = [
    SANCase(fen: FENTests.startFEN, uci: "e2e4", san: "e4", note: "pawn push"),
    SANCase(fen: FENTests.startFEN, uci: "g1f3", san: "Nf3", note: "knight"),
    SANCase(fen: "4k3/8/8/8/8/8/8/1N3N1K w - - 0 1", uci: "b1d2", san: "Nbd2", note: "file disambiguation"),
    SANCase(fen: "4k3/8/8/8/8/8/8/1N3N1K w - - 0 1", uci: "f1d2", san: "Nfd2", note: "file disambiguation"),
    SANCase(fen: "4k3/8/8/R7/8/8/8/R6K w - - 0 1", uci: "a1a3", san: "R1a3", note: "rank disambiguation"),
    SANCase(fen: "4k3/8/8/R7/8/8/8/R6K w - - 0 1", uci: "a5a3", san: "R5a3", note: "rank disambiguation"),
    SANCase(fen: "4k2K/8/8/8/8/Q7/8/Q1Q5 w - - 0 1", uci: "a1b2", san: "Qa1b2", note: "file and rank disambiguation"),
    SANCase(fen: "4k2K/8/8/8/8/Q7/8/Q1Q5 w - - 0 1", uci: "c1b2", san: "Qcb2", note: "file disambiguation among three"),
    SANCase(fen: "4k2K/8/8/8/8/Q7/8/Q1Q5 w - - 0 1", uci: "a3b2", san: "Q3b2", note: "rank disambiguation among three"),
    SANCase(fen: "4k3/8/8/8/8/8/8/1N2KN1r w - - 0 1", uci: "b1d2", san: "Nd2", note: "pinned rival needs no disambiguation"),
    SANCase(fen: "4k3/8/8/3p4/4P3/8/8/4K3 w - - 0 1", uci: "e4d5", san: "exd5", note: "pawn capture"),
    SANCase(fen: "4k3/8/8/3p4/2N1P3/8/8/4K3 w - - 0 1", uci: "c4b6", san: "Nb6", note: "quiet knight move"),
    SANCase(fen: "4k3/8/8/3p4/2N1P3/8/8/4K3 w - - 0 1", uci: "c4e5", san: "Ne5", note: "knight"),
    SANCase(fen: "4k3/8/1p6/3p4/2N1P3/8/8/4K3 w - - 0 1", uci: "c4b6", san: "Nxb6", note: "piece capture"),
    SANCase(fen: "4k3/8/8/3pP3/8/8/8/4K3 w - d6 0 1", uci: "e5d6", san: "exd6", note: "en passant"),
    SANCase(fen: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1", uci: "a7a8q", san: "a8=Q+", note: "promotion with check"),
    SANCase(fen: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1", uci: "a7a8n", san: "a8=N", note: "underpromotion"),
    SANCase(fen: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1", uci: "a7a8b", san: "a8=B", note: "underpromotion"),
    SANCase(fen: "1r2k3/P7/8/8/8/8/8/4K3 w - - 0 1", uci: "a7b8r", san: "axb8=R+", note: "capture promotion with check"),
    SANCase(fen: "4k3/8/8/8/8/8/p7/4K3 b - - 0 1", uci: "a2a1q", san: "a1=Q+", note: "black promotion with check"),
    SANCase(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", uci: "e1g1", san: "O-O", note: "kingside castling"),
    SANCase(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1", uci: "e1c1", san: "O-O-O", note: "queenside castling"),
    SANCase(fen: "r3k2r/8/8/8/8/8/8/R3K2R b KQkq - 0 1", uci: "e8c8", san: "O-O-O", note: "black queenside castling"),
    SANCase(fen: "5k2/8/8/8/8/8/8/4K2R w K - 0 1", uci: "e1g1", san: "O-O+", note: "castling with check"),
    SANCase(fen: "3k4/8/8/8/8/8/8/R3K3 w Q - 0 1", uci: "e1c1", san: "O-O-O+", note: "queenside castling with check"),
    SANCase(fen: "rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2", uci: "d8h4", san: "Qh4#", note: "checkmate"),
    SANCase(fen: "6k1/5ppp/8/8/8/8/8/3R2K1 w - - 0 1", uci: "d1d8", san: "Rd8#", note: "back-rank mate"),
    SANCase(fen: "7k/5Q2/8/6K1/8/8/8/8 w - - 0 1", uci: "g5g6", san: "Kg6", note: "stalemating move has no suffix"),
    SANCase(fen: "k7/8/1QK5/8/8/8/8/8 w - - 0 1", uci: "b6b7", san: "Qb7#", note: "queen mate"),
    SANCase(fen: "4k3/2q3r1/1PP2q2/7K/6Q1/b7/4b3/N7 b - - 0 1", uci: "c7f7", san: "Qcf7#", note: "mate where the only blocker is diagonally pinned"),
    SANCase(fen: "8/8/8/8/8/2k5/1p6/1K6 b - - 0 1", uci: "c3b3", san: "Kb3", note: "king move"),
]

@Suite("SAN")
struct SANTests {
    @Test(arguments: sanCases)
    func knownCases(_ sanCase: SANCase) throws {
        let position = try Position(fen: sanCase.fen)
        let move = try #require(Move(uci: sanCase.uci))
        #expect(position.san(for: move) == sanCase.san)
        #expect(position.move(fromSAN: sanCase.san) == move)
    }

    @Test func illegalMovesHaveNoSAN() throws {
        #expect(Position.start.san(for: Move(uci: "e2e5")!) == nil)
        #expect(Position.start.san(for: Move(uci: "e7e5")!) == nil)
        let promotion = try Position(fen: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
        #expect(promotion.san(for: Move(uci: "a7a8")!) == nil)
    }

    @Test func sanLine() throws {
        let scholarsMate = ["e2e4", "e7e5", "d1h5", "b8c6", "f1c4", "g8f6", "h5f7"]
        #expect(Position.start.sanLine(scholarsMate) == ["e4", "e5", "Qh5", "Nc6", "Bc4", "Nf6", "Qxf7#"])
        #expect(Position.start.sanLine(["e2e4", "e2e4", "d2d4"]) == ["e4"])
        #expect(Position.start.sanLine(["e2e4", "e7e5", "garbage", "g1f3"]) == ["e4", "e5"])
        #expect(Position.start.sanLine(["0000"]) == [])
        #expect(Position.start.sanLine([]) == [])
        let promotionLine = try Position(fen: "8/1P5k/8/8/8/8/6p1/K7 w - - 0 1").sanLine(["b7b8q", "g2g1q", "a1a2", "g1a7"])
        #expect(promotionLine == ["b8=Q", "g1=Q+", "Ka2", "Qa7+"])
    }

    @Test func parsingSANVariants() throws {
        let castling = try Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
        #expect(castling.move(fromSAN: "0-0") == Move(uci: "e1g1"))
        #expect(castling.move(fromSAN: "O-O-O") == Move(uci: "e1c1"))
        #expect(Position.start.move(fromSAN: "Nf3!?") == Move(uci: "g1f3"))
        #expect(Position.start.move(fromSAN: "Nf6") == nil)
        #expect(Position.start.move(fromSAN: "") == nil)
        let promotion = try Position(fen: "4k3/P7/8/8/8/8/8/4K3 w - - 0 1")
        #expect(promotion.move(fromSAN: "a8Q") == Move(uci: "a7a8q"))
        #expect(promotion.move(fromSAN: "a8=Q+") == Move(uci: "a7a8q"))
    }
}
