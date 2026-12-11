import ChessCore
@_spi(Testing) import ChessVision
import Foundation
#if os(Android)
import Android
#else
import Darwin
#endif

public typealias Classify = @convention(c) (
    UnsafeMutableRawPointer?, UnsafePointer<Float>?, Int32, UnsafeMutablePointer<Float>?, Int32
) -> Int32

private struct PlatformClassifier: SquareClassifier, @unchecked Sendable {
    let classifyBatch: Classify
    // JNI provides a synchronous callback on the same thread. This context never escapes the call.
    let context: UnsafeMutableRawPointer?
    let inputSize = 64
    let confidenceTemperature = 0.39 // Calibration of the shipping 1.1.0 model.

    func classify(crops: [Float]) throws -> [CellPrediction] {
        let width = PieceClasses.all.count
        var outputs = [Float](repeating: 0, count: 64 * (width + 1))
        let result = crops.withUnsafeBufferPointer { input in
            outputs.withUnsafeMutableBufferPointer { output in
                classifyBatch(context, input.baseAddress, Int32(input.count), output.baseAddress, Int32(output.count))
            }
        }
        guard result == 1, outputs.allSatisfy(\.isFinite) else { throw BridgeError.classifier }
        return (0..<64).map { index in
            let row = outputs[(index * width)..<((index + 1) * width)]
            let maximum = row.max() ?? 0
            let exponents = row.map { expf($0 - maximum) }
            let sum = exponents.reduce(0, +)
            return CellPrediction(probabilities: exponents.map { $0 / sum },
                                  highlightProbability: 1 / (1 + expf(-outputs[64 * width + index])))
        }
    }
}

private enum BridgeError: Error {
    case classifier
}

private func json(_ fields: [String: Any]) -> UnsafeMutablePointer<CChar>? {
    guard let bytes = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]),
          let value = String(data: bytes, encoding: .utf8) else { return nil }
    return strdup(value)
}

@_cdecl("cbm_free")
public func cbmFree(_ value: UnsafeMutablePointer<CChar>?) {
    free(value)
}

@_cdecl("cbm_recognize")
public func cbmRecognize(_ bytes: UnsafePointer<UInt8>?, _ width: Int32, _ height: Int32,
                  _ classifier: Classify?, _ context: UnsafeMutableRawPointer?) -> UnsafeMutablePointer<CChar>? {
    guard let bytes, let classifier, width > 0, height > 0, width <= 4096, height <= 4096 else {
        return json(["error": "invalidImage"])
    }
    let count = Int(width) * Int(height) * 4
    let image = RGBAImage(width: Int(width), height: Int(height),
                          data: Array(UnsafeBufferPointer(start: bytes, count: count)),
                          hasTransparency: stride(from: 3, to: count, by: 4).contains { bytes[$0] < RGBAImage.opaqueAlpha })
    let recognizer = BoardRecognizer(classifier: PlatformClassifier(classifyBatch: classifier, context: context),
                                     readsCoordinateText: false)
    do {
        #if os(Android)
        let result = try recognizer.analyze(image).result
        #else
        guard let source = image.makeCGImage() else { return json(["error": "invalidImage"]) }
        let result = try recognizer.analyze(image, source: source).result
        #endif
        let rect = result.boardRect
        return json([
            "fen": result.position().fen,
            "whiteAtBottom": result.whiteAtBottom,
            "doubts": result.doubts.map(\.description),
            "uncertainSquares": result.squareConfidences.indices.filter {
                result.squareConfidences[$0] < BoardRecognizer.confidentSquareProbability
            },
            "rect": [Double(rect.minX), Double(rect.minY), Double(rect.width), Double(rect.height)],
        ])
    } catch RecognitionError.boardNotFound {
        return json(["error": "boardNotFound"])
    } catch RecognitionError.invalidImage {
        return json(["error": "invalidImage"])
    } catch {
        return json(["error": "classifier"])
    }
}

@_cdecl("cbm_position")
public func cbmPosition(_ value: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let value, var position = try? Position(fen: String(cString: value)) else {
        return json(["error": "invalidPosition"])
    }
    position.removeInconsistentCastlingRights()
    position.removeInvalidEnPassant()
    let problems = position.validate()
    if problems == [.noLegalMoves] {
        return json(["terminal": position.isInCheck(position.sideToMove) ? "checkmate" : "stalemate",
                     "fen": position.fen])
    }
    return json(["fen": position.fen, "issues": problems.map(\.description)])
}

@_cdecl("cbm_move")
public func cbmMove(_ fen: UnsafePointer<CChar>?, _ suggestion: UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>? {
    guard let fen, let suggestion, let position = try? Position(fen: String(cString: fen)),
          let move = Move(uci: String(cString: suggestion)), let piece = position.board[move.from.index],
          let notation = position.san(for: move), let after = position.applying(move) else {
        return json(["error": "invalidMove"])
    }
    let isCastle = piece.kind == .king && abs(move.from.file - move.to.file) == 2
    let isCapture = position.board[move.to.index] != nil ||
        (piece.kind == .pawn && move.from.file != move.to.file)
    var description: [String: Any] = [
        "uci": move.uci,
        "san": notation,
        "piece": String(piece.fenCharacter),
        "from": move.from.index,
        "to": move.to.index,
        "toName": move.to.algebraic,
        "capture": isCapture,
        "enPassant": isCapture && position.board[move.to.index] == nil,
        "castle": isCastle ? (move.to.file > move.from.file ? "king" : "queen") : "",
        "fenAfter": after.fen,
    ]
    if let promotion = move.promotion {
        description["promotion"] = String(promotion.lowercaseLetter)
    }
    return json(description)
}
