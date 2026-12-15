// swift-tools-version: 6.2
// legibility:description: A bounded, closed extraction language: rules are data that a small interpreter evaluates over JSON, with hard cost limits and no code execution.
//
// 6.2, not the local toolchain's default: a tools-version above a consumer's compiler is a
// resolution failure on the machine that matters.

import PackageDescription

let package = Package(
    name: "SwiftExtractionRules",
    // The same floor as SwiftSigning. The library is Foundation-only and would build lower;
    // the floor is set by the consumers, not by the code.
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .visionOS(.v1),
    ],
    products: [
        .library(
            name: "SwiftExtractionRules",
            targets: ["SwiftExtractionRules"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.4.3"),
    ],
    targets: [
        .target(
            name: "SwiftExtractionRules",
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
        // Internal, not a product: the reference document and program the memory probe measures, shared by the probe and by the
        // tests that guard it against drifting from the in-suite generator. Foundation only.
        .target(
            name: "ExtractionProbeSupport",
            dependencies: ["SwiftExtractionRules"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
        // Internal, not a product: the fresh-process memory probe. See the README's Development section.
        .executableTarget(
            name: "extraction-probe",
            dependencies: ["SwiftExtractionRules", "ExtractionProbeSupport"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
        // Launches the probe as a child process and asserts the budget (macOS and Linux; skipped, visibly, elsewhere).
        .testTarget(
            name: "ExtractionProbeTests",
            dependencies: ["extraction-probe"],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
        .testTarget(
            name: "SwiftExtractionRulesTests",
            dependencies: ["SwiftExtractionRules", "ExtractionProbeSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
    ]
)
