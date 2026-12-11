import CoreML
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 4 else { fatalError("Expected model, input, and output paths") }
let settings = MLModelConfiguration()
settings.computeUnits = .cpuOnly
let model = try MLModel(contentsOf: URL(fileURLWithPath: arguments[1]), configuration: settings)
let input = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
let inputSize = 64 * 3 * 64 * 64 * MemoryLayout<Float>.size
precondition(input.count % inputSize == 0)
let squares = try MLMultiArray(shape: [64, 3, 64, 64], dataType: .float32)
var output: [Float] = []
for offset in stride(from: 0, to: input.count, by: inputSize) {
    _ = input.withUnsafeBytes { bytes in
        memcpy(squares.dataPointer, bytes.baseAddress! + offset, inputSize)
    }
    let result = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["squares": squares]))
    for name in ["logits", "highlight"] {
        guard let values = result.featureValue(for: name)?.multiArrayValue else { fatalError(name) }
        for index in 0..<values.count { output.append(values[index].floatValue) }
    }
}
try output.withUnsafeBytes { bytes in
    try Data(bytes).write(to: URL(fileURLWithPath: arguments[3]))
}
