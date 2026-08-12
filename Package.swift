// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UltraLiveTranscribe",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "UltraLiveTranscribeCore", targets: ["UltraLiveTranscribeCore"]),
        .executable(name: "UltraLiveTranscribe", targets: ["UltraLiveTranscribe"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.15.5")
    ],
    targets: [
        .target(
            name: "UltraLiveTranscribeCore",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio")
            ]
        ),
        .executableTarget(
            name: "UltraLiveTranscribe",
            dependencies: ["UltraLiveTranscribeCore"]
        ),
        .testTarget(
            name: "UltraLiveTranscribeCoreTests",
            dependencies: ["UltraLiveTranscribeCore"]
        ),
    ]
)
