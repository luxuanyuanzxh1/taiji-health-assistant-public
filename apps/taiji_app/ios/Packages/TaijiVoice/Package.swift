// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TaijiVoice",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "TaijiVoice", targets: ["TaijiVoice"])],
    dependencies: [.package(path: "../SileroVAD")],
    targets: [
        .target(name: "TaijiVoice", dependencies: [.product(name: "SileroVAD", package: "SileroVAD")]),
        .testTarget(name: "TaijiVoiceTests", dependencies: ["TaijiVoice"], resources: [.copy("Fixtures")]),
    ]
)
