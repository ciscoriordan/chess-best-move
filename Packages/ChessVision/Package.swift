// swift-tools-version: 6.2
import PackageDescription

// The image-processing loops (board detection, cell statistics, board resampling) are
// about 20 times slower without optimization, which makes `swift test` and Debug builds
// of the app misleadingly slow. Optimize this module in every configuration.
let optimizeAlways: [SwiftSetting] = [
    .unsafeFlags(["-O"], .when(configuration: .debug)),
]

let package = Package(
    name: "ChessVision",
    platforms: [.iOS(.v26), .macOS(.v14)],
    products: [
        .library(name: "ChessVision", targets: ["ChessVision"]),
        .executable(name: "chessvision-eval", targets: ["chessvision-eval"]),
    ],
    dependencies: [
        .package(path: "../ChessCore"),
    ],
    targets: [
        .target(
            name: "ChessVision",
            dependencies: ["ChessCore"],
            resources: [
                // Model/ holds only PieceClassifier.mlmodelc, the compiled Core ML model, copied as
                // is so `swift build` needs no Core ML code generation. Its source package and
                // metadata (training provenance) live in ModelSource/, outside the target, and
                // never ship.
                .copy("Model"),
            ],
            swiftSettings: optimizeAlways
        ),
        .executableTarget(
            name: "chessvision-eval",
            dependencies: ["ChessVision", "ChessCore"],
            swiftSettings: optimizeAlways
        ),
        .testTarget(
            name: "ChessVisionTests",
            dependencies: ["ChessVision", "ChessCore"]
        ),
    ]
)
