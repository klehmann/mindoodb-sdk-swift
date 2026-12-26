// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MindooDB",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "MindooDB", targets: ["MindooDB"])],
    targets: [
        .binaryTarget(name: "mindoodb_ffiFFI", path: "MindooDBCore.xcframework"),
        // The generated part is not written for the checks of Swift 6.
        .target(name: "MindooDB", dependencies: ["mindoodb_ffiFFI"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "MindooDBTests", dependencies: ["MindooDB"]),
    ]
)
