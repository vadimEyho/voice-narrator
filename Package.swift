// swift-tools-version: 6.2
import PackageDescription
let package = Package(
    name: "AirflowNarrator",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "AirflowNarrator", targets: ["AirflowNarrator"]),
               .executable(name: "NarratorCheck", targets: ["NarratorCheck"]),
               .executable(name: "voice-narrator", targets: ["VoiceNarratorCLI"])],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio.git",
                 revision: "5be40c5efd544dfa8dcc6feea22c8068e5a10763", traits: ["TTS"])
    ],
    targets: [
        .target(name: "NarrationCore", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
        .executableTarget(name: "AirflowNarrator", dependencies: ["NarrationCore"]),
        .executableTarget(name: "NarratorCheck", dependencies: ["NarrationCore"]),
        .executableTarget(name: "VoiceNarratorCLI", dependencies: ["NarrationCore"])
    ]
)
