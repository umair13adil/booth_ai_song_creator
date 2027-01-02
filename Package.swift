// swift-tools-version:5.9
import PackageDescription

// BoothSound is Booth's own sound engine (Quick Vocal's vocal chain, mixing, mastering and files). It uses only Foundation,
// so it builds and its tests run on Linux too: `swift test --filter BoothSoundTests`.
// BoothOrchestra is Realtime Orchestra's core (the score, the agents, the conductor and the synth), the same rules as
// the Windows app's Booth.Core/Orchestra. It also uses only Foundation: `swift test --filter BoothOrchestraTests`.
// BoothTune is Tune a vocal's core (pitch tracking, the notes, the voice shifter) and the live tuner's voice, the same
// as the Windows app's VoiceTuner and Live. Foundation only: `swift test --filter BoothTuneTests`.
var products: [Product] = [
    .library(name: "BoothSound", targets: ["BoothSound"]),
    .library(name: "BoothOrchestra", targets: ["BoothOrchestra"]),
    .library(name: "BoothTune", targets: ["BoothTune"]),
]
var targets: [Target] = [
    .target(name: "BoothSound", path: "Sources/BoothSound"),
    .testTarget(name: "BoothSoundTests", dependencies: ["BoothSound"], path: "Tests/BoothSoundTests"),
    .target(name: "BoothOrchestra", dependencies: ["BoothSound"], path: "Sources/BoothOrchestra"),
    .testTarget(name: "BoothOrchestraTests", dependencies: ["BoothOrchestra"], path: "Tests/BoothOrchestraTests"),
    .target(name: "BoothTune", dependencies: ["BoothSound"], path: "Sources/BoothTune"),
    .testTarget(name: "BoothTuneTests", dependencies: ["BoothTune"], path: "Tests/BoothTuneTests"),
]
var dependencies: [Package.Dependency] = []
#if os(macOS)
// Extract a vocal runs its voice model in Microsoft's ONNX Runtime, as the Windows app does. Only the Mac app uses it.
dependencies += [.package(url: "https://github.com/microsoft/onnxruntime-swift-package-manager", from: "1.20.0")]
products += [.executable(name: "Booth", targets: ["Booth"])]
targets += [
    .executableTarget(
        name: "Booth",
        dependencies: ["BoothSound", "BoothOrchestra", "BoothTune",
                       .product(name: "onnxruntime", package: "onnxruntime-swift-package-manager")],
        path: "Sources/Booth",
        resources: [.copy("Resources/booth_drums.lua")]
    ),
    .testTarget(
        name: "BoothTests",
        dependencies: ["Booth"],
        path: "Tests/BoothTests"
    ),
]
#endif

let package = Package(
    name: "Booth",
    platforms: [.macOS(.v14), .iOS(.v17)],
    // Other apps (the iPhone app) use Booth's sound engine as a package.
    products: products,
    dependencies: dependencies,
    targets: targets
)
