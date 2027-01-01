// swift-tools-version:5.9
import PackageDescription

// BoothSound is Booth's own sound engine (Quick Vocal's vocal chain, mixing, mastering and files). It uses only Foundation,
// so it builds and its tests run on Linux too: `swift test --filter BoothSoundTests`.
var products: [Product] = [.library(name: "BoothSound", targets: ["BoothSound"])]
var targets: [Target] = [
    .target(name: "BoothSound", path: "Sources/BoothSound"),
    .testTarget(name: "BoothSoundTests", dependencies: ["BoothSound"], path: "Tests/BoothSoundTests"),
]
#if os(macOS)
products += [.executable(name: "Booth", targets: ["Booth"])]
targets += [
    .executableTarget(
        name: "Booth",
        dependencies: ["BoothSound"],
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
