import ChessCore
import Foundation
import Testing

@Suite("Basic types")
struct TypesTests {
    @Test func squareIndexing() throws {
        let a1 = try #require(Square("a1"))
        let h1 = try #require(Square("h1"))
        let a8 = try #require(Square("a8"))
        let h8 = try #require(Square("h8"))
        #expect(a1.index == 0 && h1.index == 7 && a8.index == 56 && h8.index == 63)
        let e4 = try #require(Square("e4"))
        #expect(e4.file == 4 && e4.rank == 3 && e4.index == 28)
        #expect(Square(file: 4, rank: 3) == e4)
        #expect(Square(index: 28) == e4)
        #expect(e4.algebraic == "e4")
        for index in 0..<64 {
            let square = try #require(Square(index: index))
            #expect(Square(square.algebraic) == square)
            #expect(Square(file: square.file, rank: square.rank) == square)
        }
        #expect(Square.all.count == 64 && Square.all[63] == h8)
    }

    @Test(arguments: ["", "e", "e9", "i1", "E4", "e0", "e44", "4e", " e4"])
    func squareRejectsGarbage(_ text: String) {
        #expect(Square(text) == nil)
    }

    @Test func squareRangeChecks() {
        #expect(Square(file: -1, rank: 0) == nil)
        #expect(Square(file: 8, rank: 0) == nil)
        #expect(Square(file: 0, rank: 8) == nil)
        #expect(Square(index: -1) == nil)
        #expect(Square(index: 64) == nil)
    }

    @Test func pieceFENCharacters() {
        for character in "PNBRQKpnbrqk" {
            let piece = Piece(fenCharacter: character)
            #expect(piece.fenCharacter == character)
            #expect(piece.color == (character.isUppercase ? .white : .black))
        }
        #expect(Piece(fenCharacter: "N") == Piece(color: .white, kind: .knight))
        #expect(Piece(fenCharacter: "q") == Piece(color: .black, kind: .queen))
        #expect(Piece(validatingFENCharacter: "x") == nil)
        #expect(Piece(validatingFENCharacter: "1") == nil)
        #expect(PieceColor.white.opposite == .black && PieceColor.black.opposite == .white)
        #expect(PieceKind.allCases.count == 6)
    }

    @Test func moveUCI() throws {
        let move = try #require(Move(uci: "e2e4"))
        #expect(move.from == Square("e2") && move.to == Square("e4") && move.promotion == nil)
        #expect(move.uci == "e2e4")
        let promotion = try #require(Move(uci: "e7e8q"))
        #expect(promotion.promotion == .queen && promotion.uci == "e7e8q")
        #expect(Move(uci: "a2a1N")?.uci == "a2a1n")
    }

    @Test(arguments: ["", "0000", "e2", "e2e", "e2e2", "e2e9", "e7e8k", "e7e8p", "e7e8x", "e2e4qq", "E2E4"])
    func moveRejectsGarbage(_ text: String) {
        #expect(Move(uci: text) == nil)
    }

    @Test func castlingRightsFEN() {
        #expect(CastlingRights.all.fen == "KQkq")
        #expect(CastlingRights().fen == "-")
        #expect(CastlingRights([.blackQueenside, .whiteKingside]).fen == "Kq")
    }

    @Test func codableRoundTrips() throws {
        struct History: Codable, Equatable {
            var squares: [Square]
            var pieces: [Piece?]
            var colors: [PieceColor]
            var kinds: [PieceKind]
            var moves: [Move]
            var rights: CastlingRights
            var position: Position
        }
        let history = History(
            squares: [Square("a1")!, Square("h8")!],
            pieces: [Piece(fenCharacter: "K"), nil, Piece(fenCharacter: "p")],
            colors: [.white, .black],
            kinds: PieceKind.allCases,
            moves: [Move(uci: "e2e4")!, Move(uci: "b7b8n")!],
            rights: [.whiteKingside, .blackQueenside],
            position: try Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 3 17")
        )
        let data = try JSONEncoder().encode(history)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(json.contains("\"e2e4\"") && json.contains("\"b7b8n\"") && json.contains("\"h8\"") && json.contains("\"K\""))
        #expect(json.contains("\"white\"") && json.contains("\"knight\""))
        #expect(try JSONDecoder().decode(History.self, from: data) == history)

        #expect(throws: DecodingError.self) { try JSONDecoder().decode([Square].self, from: Data("[\"z9\"]".utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([Move].self, from: Data("[\"e2\"]".utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([Piece].self, from: Data("[\"X\"]".utf8)) }
        #expect(throws: DecodingError.self) { try JSONDecoder().decode([Position].self, from: Data("[\"garbage\"]".utf8)) }
    }
}
