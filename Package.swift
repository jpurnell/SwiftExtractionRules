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
        .testTarget(
            name: "SwiftExtractionRulesTests",
            dependencies: ["SwiftExtractionRules"],
            resources: [.copy("Fixtures")],
            swiftSettings: [
                .enableUpcomingFeature("ApproachableConcurrency"),
            ]
        ),
    ]
)
