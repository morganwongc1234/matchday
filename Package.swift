// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Matchday",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "MatchdayCore"),
        .executableTarget(name: "Matchday", dependencies: ["MatchdayCore"]),
        .testTarget(name: "MatchdayCoreTests", dependencies: ["MatchdayCore"], resources: [.copy("Fixtures")]),
    ]
)
