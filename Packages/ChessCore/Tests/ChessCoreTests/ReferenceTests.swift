import ChessCore
import Foundation
import Testing

/// Replays the seeded games in Resources/python_chess_reference.json (written by
/// Scripts/generate_reference.py with python-chess) and compares every position's FEN,
/// legal move set and SAN strings. The same checks run on the file's random placements,
/// which put pinned pieces in every direction from their king.
@Suite("python-chess reference")
struct ReferenceTests {
    struct Reference: Decodable {
        struct Game: Decodable {
            let start: String
            let positions: [Record]
        }

        struct Record: Decodable {
            let fen: String
            let moves: [String: String]
            let played: String?
        }

        let generator: String
        let games: [Game]
        let placements: [Record]
    }

    private func loadReference() throws -> Reference {
        let url = try #require(Bundle.module.url(forResource: "python_chess_reference", withExtension: "json", subdirectory: "Resources"))
        return try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url))
    }

    @Test func gamesMatchPythonChess() throws {
        let reference = try loadReference()
        var positionsChecked = 0
        var movesChecked = 0

        for (gameIndex, game) in reference.games.enumerated() {
            let first = try #require(game.positions.first)
            var position = try Position(fen: first.fen)
            for (ply, record) in game.positions.enumerated() {
                let context = "game \(gameIndex) ply \(ply) \(record.fen)"
                try #require(position.fen == record.fen, "FEN mismatch at \(context): got \(position.fen)")

                let legal = position.legalMoves()
                let ours = Set(legal.map(\.uci))
                try #require(ours == Set(record.moves.keys),
                             "legal moves at \(context): extra \(ours.subtracting(record.moves.keys).sorted()), missing \(Set(record.moves.keys).subtracting(ours).sorted())")
                for move in legal {
                    let expected = record.moves[move.uci]
                    #expect(position.san(for: move) == expected, "SAN of \(move.uci) at \(context)")
                    movesChecked += 1
                }

                #expect(position.validate().contains(.noLegalMoves) == legal.isEmpty)
                positionsChecked += 1

                guard let played = record.played else { break }
                let move = try #require(Move(uci: played))
                let playedSAN = try #require(record.moves[played])
                #expect(position.move(fromSAN: playedSAN) == move, "parse \(playedSAN) at \(context)")
                position = try #require(position.applying(move), "apply \(played) at \(context)")
            }
        }
        print("reference (\(reference.generator)): \(positionsChecked) positions, \(movesChecked) moves checked")
        #expect(positionsChecked > 1000)
    }

    @Test func placementsMatchPythonChess() throws {
        let reference = try loadReference()
        var movesChecked = 0
        for (index, record) in reference.placements.enumerated() {
            let context = "placement \(index) \(record.fen)"
            let position = try Position(fen: record.fen)
            #expect(position.fen == record.fen, "FEN mismatch at \(context)")

            let legal = position.legalMoves()
            let ours = Set(legal.map(\.uci))
            #expect(ours == Set(record.moves.keys),
                    "legal moves at \(context): extra \(ours.subtracting(record.moves.keys).sorted()), missing \(Set(record.moves.keys).subtracting(ours).sorted())")
            for move in legal {
                #expect(position.san(for: move) == record.moves[move.uci], "SAN of \(move.uci) at \(context)")
                movesChecked += 1
            }

            // The generator keeps only boards Stockfish accepts.
            let issues = position.validate()
            #expect(issues.filter { $0 != .noLegalMoves }.isEmpty, "issues \(issues) at \(context)")
            #expect(issues.contains(.noLegalMoves) == legal.isEmpty, "no legal moves at \(context)")
        }
        print("placements (\(reference.generator)): \(reference.placements.count) positions, \(movesChecked) moves checked")
        #expect(reference.placements.count >= 1000)
    }
}
