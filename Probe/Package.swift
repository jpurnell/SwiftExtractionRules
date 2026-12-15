// swift-tools-version: 6.2
// legibility:description: The fresh-process memory probe for SwiftExtractionRules and the test that asserts its budget. Test-only; a root package, never a dependency.
//
// This package is separate from the one in the parent directory on purpose. The probe is an executable (SwiftPM publishes every
// executable target of a package as a product) and its test spawns a process through swift-process-kernel (SwiftPM resolves a
// manifest's test-only dependencies for every consumer). Neither belongs in a public library's manifest, so both live here, and
// the library is reached by path. Nothing depends on this package. Run it with:
//
//     scripts/run-probe.sh        (or: swift test -c release --package-path Probe)

import PackageDescription

let package = Package(
    name: "ExtractionProbe",
    platforms: [
        .macOS(.v14),
    ],
    dependencies: [
        .package(name: "SwiftExtractionRules", path: ".."),
        .package(url: "https://github.com/jpurnell/swift-process-kernel.git", from: "1.1.0"),
    ],
    targets: [
        // The reference document and program the probe measures (the root package's tests pin the same bytes).
        .target(
            name: "ExtractionProbeSupport",
            dependencies: [.product(name: "SwiftExtractionRules", package: "SwiftExtractionRules")],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        .executableTarget(
            name: "extraction-probe",
            dependencies: [
                .product(name: "SwiftExtractionRules", package: "SwiftExtractionRules"),
                "ExtractionProbeSupport",
            ],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
        // Launches the probe as a child process and asserts the budget.
        .testTarget(
            name: "ExtractionProbeTests",
            dependencies: [
                "extraction-probe",
                "ExtractionProbeSupport",
                .product(name: "ProcessKernel", package: "swift-process-kernel"),
            ],
            swiftSettings: [.enableUpcomingFeature("ApproachableConcurrency")]
        ),
    ]
)
