// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TaxCollector",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TaxCore", targets: ["TaxCore"]),
        // What another app needs to show Tax Collector's screens: the state, the commands, and the client.
        .library(name: "TaxCollectorKit", targets: ["TaxCollectorKit"]),
        // Tax Collector's screens, talking to a TCClient.
        .library(name: "TaxCollectorUI", targets: ["TaxCollectorUI"]),
    ],
    targets: [
        .target(name: "TaxCore"),
        .target(name: "TaxCollectorKit", dependencies: ["TaxCore"]),
        .target(name: "TaxCollectorUI", dependencies: ["TaxCore", "TaxCollectorKit"]),
        .executableTarget(name: "TaxCollector", dependencies: ["TaxCore", "TaxCollectorKit", "TaxCollectorUI"]),
        // Checks a running test copy over XPC, the way Ledger talks to it.
        .executableTarget(name: "tc-probe", dependencies: ["TaxCore", "TaxCollectorKit"], path: "Sources/TCProbe"),
        .executableTarget(name: "taxcore-check", dependencies: ["TaxCore", "TaxCollectorKit"], path: "Sources/TaxCoreCheck"),
    ]
)
