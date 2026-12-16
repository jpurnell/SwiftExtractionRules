# Probe

The fresh-process memory and time probe for SwiftExtractionRules, built on SwiftResourceMeter (by path, `../../SwiftResourceMeter`, until it is tagged), and the test that asserts its declared budget. Test-only; a root package that
nothing depends on. It is separate from the library's package on purpose: the probe is an executable (SwiftPM publishes every
executable target as a product) and its test spawns a process through the meter's runner, which resolves `swift-process-kernel` (SwiftPM resolves a
manifest's dependencies for every consumer). The library is reached by path (`..`).

**The root `swift test` does not run this package.** Run it before tagging a release, and record the figures:

```bash
scripts/run-probe.sh                   # from the repository root: release tests, then the one result line
swift test -c release --package-path Probe
swift run -c release --package-path Probe extraction-probe --file snapshot.json   # a real snapshot (path never printed)
```

- `extraction-probe` builds the reference document, runs the extractor once and prints one `meter=1` line (the meter's format; see
  its `ResultLine`), with the fuel and the time reference as `x_` extras. Options: `--document <name>`, `--file <path>`,
  `--selftest-allocate <MiB>`.
- `ExtractionProbeSupport` holds the reference document generator and program. The root package's tests pin the same bytes by
  length and FNV-1a digest, as do this package's (`ProbeWorkloadTests`); the constants must change together.
- **`../resource-budget.json` is the one place holding the ceilings** (id `extraction.realistic-8mib`);
  `Tests/ExtractionProbeTests/ProbeBudgetTests.swift` reads it as data, and pins the memory ceilings to the figures below.

The metric is the peak resident size in bytes (`ru_maxrss` on macOS; `VmHWM` on Linux, where `ru_maxrss` is inherited across
`exec`). `delta` is the whole job from before the document is built; `runDelta` is the extractor's own growth with the input
held. The test asserts the minimum of five fresh runs per ceiling for the build configuration it ran in. iOS and visionOS cannot
spawn processes, and this package is not built for them.

## How the ceilings were calibrated

Memory (2026-12-15): Apple silicon macOS, Swift 6.4.3, release, 20 fresh-process runs on a machine under heavy load (load average
above 40). `runDelta`: minimum 34.68 MB, median 34.89 MB, maximum 34.95 MB, so the 40 MB ceiling leaves 13 percent. `delta`:
minimum 43.22 MB, median 43.43 MB, maximum 43.50 MB, so the 50 MB ceiling leaves 15 percent. Spread over 20 runs 0.26 MB (0.6
percent); the margin is for toolchain and platform differences, not noise. Linux, x86_64, Swift 6.4.3, release, 20 runs: `runDelta`
minimum 35.10 MB, maximum 35.44 MB; `delta` minimum 44.25 MB, median 44.44 MB, maximum 44.71 MB (the same ceilings leave 12
percent on Linux). Debug: only the 120 MB sanity bound on `delta` (about 43.8 MB observed). Recalibrate on a toolchain or document
change and record the runs here.

Time (2026-12-16, macOS arm64, Swift 6.4.3, 16 runs sequential at load average about 9 and 32 runs with 8 probes in parallel):
the probe's whole-run CPU time (it includes building the 8 MiB document, the extractor and the extraction) over the larger of the
two reference readings. Release: 2.17 to 2.24 sequential, largest 2.64 loaded; ceiling 8. Debug: 117 to 122 sequential, largest
136 loaded; ceiling 410. The ceiling is about three times the largest ratio seen, as the in-suite time bounds were set.
