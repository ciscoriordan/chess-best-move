import ChessCore
import Foundation
import Testing

struct PerftCase: Sendable, CustomTestStringConvertible {
    let name: String
    let fen: String
    let depth: Int
    let expected: Int

    var testDescription: String { "\(name) depth \(depth) = \(expected)" }
}

private let perftSuites: [(name: String, fen: String, counts: [Int])] = [
    ("startpos", "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1", [20, 400, 8902, 197_281, 4_865_609]),
    ("kiwipete", "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq -", [48, 2039, 97862, 4_085_603]),
    // Depth 7 is the first depth that catches a pinned piece leaving its diagonal
    // (a wrong pin line gave 178,633,691).
    ("position3", "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - -", [14, 191, 2812, 43238, 674_624, 11_030_083, 178_633_661]),
    ("position4", "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1", [6, 264, 9467, 422_333]),
    ("position4mirrored", "r2q1rk1/pP1p2pp/Q4n2/bbp1p3/Np6/1B3NBn/pPPP1PPP/R3K2R b KQ - 0 1", [6, 264, 9467, 422_333]),
    ("position5", "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8", [44, 1486, 62379, 2_103_487]),
    ("position6", "r4rk1/1pp1qppp/p1np1n2/2b1p1B1/2B1P1b1/P1NP1N2/1PP1QPPP/R4RK1 w - - 0 10", [46, 2079, 89890, 3_894_594]),
]

private let allPerftCases: [PerftCase] = perftSuites.flatMap { suite in
    suite.counts.enumerated().map { PerftCase(name: suite.name, fen: suite.fen, depth: $0.offset + 1, expected: $0.element) }
}

/// Leaf counts up to this run in every configuration; larger ones are "deep".
private let shallowLimit = 100_000

/// Deep perft runs in release builds (`swift test -c release`) or when
/// CHESSCORE_DEEP_PERFT=1 is set.
let deepPerftEnabled: Bool = {
    #if DEBUG
    return ProcessInfo.processInfo.environment["CHESSCORE_DEEP_PERFT"] == "1"
    #else
    return true
    #endif
}()

@Suite("Perft")
struct PerftTests {
    @Test(arguments: allPerftCases.filter { $0.expected <= shallowLimit })
    func shallow(_ perftCase: PerftCase) throws {
        try run(perftCase)
    }

    @Test(.enabled(if: deepPerftEnabled, "set CHESSCORE_DEEP_PERFT=1 or run swift test -c release"),
          arguments: allPerftCases.filter { $0.expected > shallowLimit })
    func deep(_ perftCase: PerftCase) throws {
        try run(perftCase)
    }

    private func run(_ perftCase: PerftCase) throws {
        let position = try Position(fen: perftCase.fen)
        let clock = ContinuousClock()
        var nodes = 0
        let elapsed = clock.measure { nodes = position.perft(perftCase.depth) }
        print("perft \(perftCase.name) depth \(perftCase.depth): \(nodes) nodes in \(elapsed)")
        #expect(nodes == perftCase.expected)
    }

    @Test func divideSumsToPerft() throws {
        let position = try Position(fen: "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq -")
        let divided = position.divide(2)
        #expect(divided.count == 48)
        #expect(divided.values.reduce(0, +) == 2039)
    }
}
