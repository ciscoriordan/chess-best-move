import ChessCore
import Foundation
import Testing

@Suite("FEN")
struct FENTests {
    static let startFEN = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

    @Test func startPosition() throws {
        #expect(Position.start.fen == Self.startFEN)
        #expect(try Position(fen: Self.startFEN) == Position.start)
        let start = Position.start
        #expect(start.board.count == 64)
        #expect(start[Square("e1")!] == Piece(color: .white, kind: .king))
        #expect(start[Square("d8")!] == Piece(color: .black, kind: .queen))
        #expect(start[Square("e4")!] == nil)
        #expect(start.sideToMove == .white && start.castlingRights == .all && start.enPassant == nil)
        #expect(start.halfmoveClock == 0 && start.fullmoveNumber == 1)
    }

    @Test(arguments: [
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
        "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
        "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1",
        "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
        "rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3",
        "8/8/8/8/8/8/8/8 b Kq - 99 250",
    ])
    func roundTrip(_ fen: String) throws {
        #expect(try Position(fen: fen).fen == fen)
    }

    @Test func missingOptionalFields() throws {
        let full = try Position(fen: Self.startFEN)
        #expect(try Position(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq -") == full)
        #expect(try Position(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0") == full)
        let twoFields = try Position(fen: "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b")
        #expect(twoFields.sideToMove == .black && twoFields.castlingRights == [] && twoFields.enPassant == nil)
        #expect(twoFields.fen == "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b - - 0 1")
        #expect(try Position(fen: "  rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR   w\tKQkq  -  0   1\n") == full)
        // Some tools write fullmove 0.
        #expect(try Position(fen: "8/8/8/8/8/8/8/8 w - - 0 0").fullmoveNumber == 1)
        // Castling letters in a non-standard order are accepted and normalized.
        #expect(try Position(fen: "r3k2r/8/8/8/8/8/8/R3K2R w qkQK - 0 1").fen == "r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1")
    }

    @Test(arguments: [
        "",
        "hello world",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1 extra",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP w KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR/8 w KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBN w KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNRR w KQkq - 0 1",
        "rnbqkbnr/pppppppp/9/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "rnbqkbnr/pppppppp/08/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "rnbqkbnr/pppppppp/7/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "rnbqkbnr/pppppppp/44/8/8/8/PPPPPPPP/RNBQKBNX w KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8//8/PPPPPPPP/RNBQKBNR w KQkq - 0 1",
        "rnbqkbnr/pppp1ppp/8/8/8/8/PPPPPPPP/RNBQKBNR x KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR W KQkq - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkqK - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w AHah - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w K-Qk - 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq e4 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq e3 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR b KQkq e6 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq z6 0 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - -1 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - a 1",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 x",
        "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 +1",
        // Clocks outside the ranges Stockfish accepts.
        "4k3/8/8/8/8/8/8/4K3 b - - 0 9223372036854775807",
        "4k3/8/8/8/8/8/8/4K3 w - - 9223372036854775807 1",
        "4k3/8/8/8/8/8/8/4K3 w - - 99999999999999999999 1",
        "4k3/8/8/8/8/8/8/4K3 w - - 32768 1",
        "4k3/8/8/8/8/8/8/4K3 w - - 0 100001",
    ])
    func rejectsGarbage(_ fen: String) {
        #expect(throws: FENError.self) { try Position(fen: fen) }
    }

    @Test func specificErrors() {
        #expect(throws: FENError.wrongFieldCount(1)) { try Position(fen: "8/8/8/8/8/8/8/8") }
        #expect(throws: FENError.invalidSideToMove("x")) { try Position(fen: "8/8/8/8/8/8/8/8 x") }
        #expect(throws: FENError.invalidCastlingRights("KK")) { try Position(fen: "8/8/8/8/8/8/8/8 w KK") }
        #expect(throws: FENError.invalidEnPassant("e3")) { try Position(fen: "8/8/8/8/8/8/8/8 w - e3") }
        #expect(throws: FENError.invalidHalfmoveClock("-3")) { try Position(fen: "8/8/8/8/8/8/8/8 w - - -3 1") }
        #expect(throws: FENError.invalidFullmoveNumber("one")) { try Position(fen: "8/8/8/8/8/8/8/8 w - - 0 one") }
        #expect(throws: FENError.invalidHalfmoveClock("32768")) { try Position(fen: "8/8/8/8/8/8/8/8 w - - 32768 1") }
        #expect(throws: FENError.invalidFullmoveNumber("100001")) { try Position(fen: "8/8/8/8/8/8/8/8 w - - 0 100001") }
    }

    @Test func clockBounds() throws {
        // The largest clocks Stockfish accepts round-trip.
        let largest = "4k3/8/8/8/8/8/8/4K3 b - - 32767 100000"
        #expect(try Position(fen: largest).fen == largest)
    }

    @Test func clocksOutOfRangeAreClampedSoTheFENParses() throws {
        let kings = try Position(fen: "4k3/8/8/8/8/8/8/4K3 w - - 0 1")
        let negative = Position(board: kings.board, halfmoveClock: -1, fullmoveNumber: -7)
        #expect(negative.halfmoveClock == 0 && negative.fullmoveNumber == 1)
        #expect(negative.fen == "4k3/8/8/8/8/8/8/4K3 w - - 0 1")
        let huge = Position(board: kings.board, halfmoveClock: .max, fullmoveNumber: .max)
        #expect(huge.fen == "4k3/8/8/8/8/8/8/4K3 w - - 32767 100000")
        #expect(try Position(fen: huge.fen) == huge)

        // The public fields can still be set to anything; `fen` and Codable stay parseable.
        var mutated = kings
        mutated.halfmoveClock = -5
        mutated.fullmoveNumber = .min
        #expect(mutated.fen == "4k3/8/8/8/8/8/8/4K3 w - - 0 1")
        let data = try JSONEncoder().encode(mutated)
        #expect(try JSONDecoder().decode(Position.self, from: data) == kings)
        mutated.halfmoveClock = .max
        mutated.fullmoveNumber = .max
        #expect(try Position(fen: mutated.fen).fen == "4k3/8/8/8/8/8/8/4K3 w - - 32767 100000")
    }

    @Test func enPassantIsKeptAsWrittenUntilNormalized() throws {
        // Written by tools that always record the skipped square, even with no capturer.
        var position = try Position(fen: "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")
        #expect(position.enPassant == Square("e3"))
        #expect(position.fen == "rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1")
        position.removeInvalidEnPassant()
        #expect(position.enPassant == nil)

        var capturable = try Position(fen: "rnbqkbnr/pppp1ppp/8/8/3Pp3/8/PPP1PPPP/RNBQKBNR b KQkq d3 0 3")
        capturable.removeInvalidEnPassant()
        #expect(capturable.enPassant == Square("d3"))
    }

    @Test func memberwiseInitAndSubscript() {
        var position = Position(board: [])
        #expect(position.board.count == 64)
        position[Square("e1")!] = Piece(fenCharacter: "K")
        position[Square("e8")!] = Piece(fenCharacter: "k")
        position.sideToMove = .black
        #expect(position.fen == "4k3/8/8/8/8/8/8/4K3 b - - 0 1")
        #expect(Position.empty.fen == "8/8/8/8/8/8/8/8 w - - 0 1")
    }
}
