#!/usr/bin/env python3
"""Generate the python-chess reference data used by ReferenceTests.swift.

Plays seeded pseudo-random games (biased toward captures, checks, promotions, castling
and en passant so the edge cases show up) from several starting positions and records,
for every position reached: the FEN, every legal move in UCI with its SAN, and the move
played. The Swift tests replay each game and compare FEN (including castling rights, the
en passant square under the legal-capture convention, and both clocks), the legal move
set and the SAN strings.

Games rarely produce unusual pin shapes, so the file also holds seeded random placements:
two kings, usually a piece pinned against its king from one of the eight directions, and
a few random extra pieces. Each placement is a position Stockfish accepts (python-chess
validity, at most two checkers, no more promoted-type pieces than missing pawns) and is
recorded with its FEN and every legal move with its SAN.

Usage (from Packages/ChessCore):
    python3 -m pip install chess
    python3 Scripts/generate_reference.py
"""

import json
import random
from pathlib import Path

import chess

SEED = 20260913
PLIES_PER_GAME = 90
GAMES_PER_START = 8

PLACEMENT_SEED = 20260916
PLACEMENTS = 1500
PIN_PROBABILITY = 0.85
MAX_EXTRA_PIECES = 8

STARTS = [
    chess.STARTING_FEN,
    "r3k2r/p1ppqpb1/bn2pnp1/3PN3/1p2P3/2N2Q1p/PPPBBPPP/R3K2R w KQkq - 0 1",
    "8/2p5/3p4/KP5r/1R3p1k/8/4P1P1/8 w - - 0 1",
    "r3k2r/Pppp1ppp/1b3nbN/nP6/BBP1P3/q4N2/Pp1P2PP/R2Q1RK1 w kq - 0 1",
    "rnbq1k1r/pp1Pbppp/2p5/8/2B5/8/PPP1NnPP/RNBQK2R w KQ - 1 8",
    "r3k2r/1pp3pp/8/8/8/8/PP3PP1/R3K2R w KQkq - 0 1",
    "4k3/1P4P1/8/8/8/8/1p4p1/4K3 w - - 0 1",
    "8/8/8/K2pP2r/8/8/8/7k w - d6 0 1",
    "rnbqkbnr/ppp1p1pp/8/3pPp2/8/8/PPPP1PPP/RNBQKBNR w KQkq f6 0 3",
    "2r3k1/1q1nbppp/r3p3/3pP3/pPpP4/P1Q2N2/2RN1PPP/2R4K b - b3 0 23",
    "6k1/5ppp/8/8/8/8/5PPP/3R2K1 w - - 0 1",
]


def interesting(board: chess.Board, move: chess.Move) -> bool:
    return (
        board.is_capture(move)
        or board.gives_check(move)
        or move.promotion is not None
        or board.is_castling(move)
        or board.is_en_passant(move)
    )


DIRECTIONS = [(0, 1), (1, 0), (1, 1), (-1, 1), (0, -1), (-1, 0), (1, -1), (-1, -1)]


def engine_accepts_material(board: chess.Board) -> bool:
    """Stockfish's rule: each knight, bishop or rook beyond two and each queen beyond one
    needs a promotion, and each promotion uses up one of the 8 pawns."""
    for color in chess.COLORS:
        pawns = len(board.pieces(chess.PAWN, color))
        promoted = (
            max(len(board.pieces(chess.KNIGHT, color)) - 2, 0)
            + max(len(board.pieces(chess.BISHOP, color)) - 2, 0)
            + max(len(board.pieces(chess.ROOK, color)) - 2, 0)
            + max(len(board.pieces(chess.QUEEN, color)) - 1, 0)
        )
        if promoted > 8 - pawns:
            return False
    return True


def place_pin(rng: random.Random, board: chess.Board, color: chess.Color) -> None:
    """Puts a piece of `color` between its king and an enemy slider on a random line."""
    king = board.king(color)
    df, dr = rng.choice(DIRECTIONS)
    line = []
    file, rank = chess.square_file(king) + df, chess.square_rank(king) + dr
    while 0 <= file <= 7 and 0 <= rank <= 7:
        line.append(chess.square(file, rank))
        file, rank = file + df, rank + dr
    if len(line) < 2:
        return
    near = rng.randrange(0, len(line) - 1)
    far = rng.randrange(near + 1, len(line))
    if any(board.piece_at(square) for square in line[: far + 1]):
        return
    pinned_kind = rng.choice([chess.QUEEN, chess.QUEEN, chess.ROOK, chess.BISHOP, chess.KNIGHT, chess.PAWN, chess.PAWN])
    if pinned_kind == chess.PAWN and chess.square_rank(line[near]) in (0, 7):
        pinned_kind = chess.QUEEN
    slider = rng.choice([chess.QUEEN, chess.BISHOP if df and dr else chess.ROOK])
    board.set_piece_at(line[near], chess.Piece(pinned_kind, color))
    board.set_piece_at(line[far], chess.Piece(slider, not color))


def random_placement(rng: random.Random) -> chess.Board:
    board = chess.Board(None)
    board.turn = rng.choice(chess.COLORS)
    white_king, black_king = rng.sample(chess.SQUARES, 2)
    board.set_piece_at(white_king, chess.Piece(chess.KING, chess.WHITE))
    board.set_piece_at(black_king, chess.Piece(chess.KING, chess.BLACK))
    if rng.random() < PIN_PROBABILITY:
        # Usually pin a piece of the side to move, sometimes one of the other side.
        place_pin(rng, board, board.turn if rng.random() < 0.8 else not board.turn)
    for _ in range(rng.randint(0, MAX_EXTRA_PIECES)):
        square = rng.choice(chess.SQUARES)
        if board.piece_at(square):
            continue
        kind = rng.choice(chess.PIECE_TYPES[:-1])
        if kind == chess.PAWN and chess.square_rank(square) in (0, 7):
            continue
        board.set_piece_at(square, chess.Piece(kind, rng.choice(chess.COLORS)))
    return board


def placements() -> list:
    rng = random.Random(PLACEMENT_SEED)
    records = []
    # Positions with more than two checkers are refused by the engine; impossible single or
    # double checks are accepted by Stockfish and ChessCore, so they stay.
    tolerated = chess.STATUS_IMPOSSIBLE_CHECK
    while len(records) < PLACEMENTS:
        board = random_placement(rng)
        if board.status() & ~tolerated or not engine_accepts_material(board):
            continue
        records.append({
            "fen": board.fen(),
            "moves": {m.uci(): board.san(m) for m in board.legal_moves},
        })
    return records


def main() -> None:
    rng = random.Random(SEED)
    games = []
    for start in STARTS:
        for _ in range(GAMES_PER_START):
            board = chess.Board(start)
            positions = []
            for _ in range(PLIES_PER_GAME):
                legal = list(board.legal_moves)
                record = {
                    "fen": board.fen(),
                    "moves": {m.uci(): board.san(m) for m in legal},
                }
                if not legal:
                    positions.append(record)
                    break
                spicy = [m for m in legal if interesting(board, m)]
                move = rng.choice(spicy) if spicy and rng.random() < 0.5 else rng.choice(legal)
                record["played"] = move.uci()
                positions.append(record)
                board.push(move)
            else:
                positions.append({
                    "fen": board.fen(),
                    "moves": {m.uci(): board.san(m) for m in board.legal_moves},
                })
            games.append({"start": start, "positions": positions})

    output = {
        "generator": f"python-chess {chess.__version__}, seed {SEED}, placement seed {PLACEMENT_SEED}",
        "games": games,
        "placements": placements(),
    }
    path = Path(__file__).resolve().parent.parent / "Tests" / "ChessCoreTests" / "Resources" / "python_chess_reference.json"
    path.write_text(json.dumps(output, separators=(",", ":")))
    count = sum(len(g["positions"]) for g in games)
    print(f"wrote {path} ({count} game positions, {len(output['placements'])} placements, "
          f"{path.stat().st_size // 1024} KiB)")


if __name__ == "__main__":
    main()
