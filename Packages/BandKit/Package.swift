// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "BandKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "BandProtocol", targets: ["BandProtocol"]),
        .library(name: "Scoring", targets: ["Scoring"]),
    ],
    targets: [
        .target(name: "BandProtocol"),
        .target(name: "Scoring"),
        .testTarget(name: "BandProtocolTests", dependencies: ["BandProtocol"]),
        .testTarget(name: "ScoringTests", dependencies: ["Scoring"]),
    ]
)
