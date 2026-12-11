// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ChessAndroid",
    products: [.library(name: "ChessAndroid", type: .dynamic, targets: ["ChessAndroid"])],
    dependencies: [
        .package(path: "../../Packages/ChessCore"),
        .package(path: "../../Packages/ChessVision"),
    ],
    targets: [
        .target(name: "ChessAndroid", dependencies: ["ChessCore", "ChessVision"]),
    ]
)
