// swift-tools-version:5.9
import PackageDescription

// BoothSound is Booth's own sound engine (Quick Vocal's vocal chain, mixing, mastering and files). It uses only Foundation,
// so it builds and its tests run on Linux too: `swift test --filter BoothSoundTests`.
// BoothOrchestra is Realtime Orchestra's core (the score, the agents, the conductor and the synth), the same rules as
// the Windows app's Booth.Core/Orchestra. It also uses only Foundation: `swift test --filter BoothOrchestraTests`.
var products: [Product] = [
    .library(name: "BoothSound", targets: ["BoothSound"]),
    .library(name: "BoothOrchestra", targets: ["BoothOrchestra"]),
]
var targets: [Target] = [
    .target(name: "BoothSound", path: "Sources/BoothSound"),
    .testTarget(name: "BoothSoundTests", dependencies: ["BoothSound"], path: "Tests/BoothSoundTests"),
    .target(name: "BoothOrchestra", dependencies: ["BoothSound"], path: "Sources/BoothOrchestra"),
    .testTarget(name: "BoothOrchestraTests", dependencies: ["BoothOrchestra"], path: "Tests/BoothOrchestraTests"),
]
#if os(macOS)
products += [.executable(name: "Booth", targets: ["Booth"])]
targets += [
    .executableTarget(
        name: "Booth",
        dependencies: ["BoothSound", "BoothOrchestra"],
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
    targets: targets
)
