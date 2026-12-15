# Probe

The fresh-process memory probe for SwiftExtractionRules, and the test that asserts its budget. Test-only; a root package that
nothing depends on. It is separate from the library's package on purpose: the probe is an executable (SwiftPM publishes every
executable target as a product) and its test spawns a process through `swift-process-kernel` (SwiftPM resolves test-only
dependencies for every consumer). The library is reached by path (`..`).

**The root `swift test` does not run this package.** Run it before tagging a release, and record the figures:

```bash
scripts/run-probe.sh                   # from the repository root: release tests, then the one result line
swift test -c release --package-path Probe
swift run -c release --package-path Probe extraction-probe --file snapshot.json   # a real snapshot (path never printed)
```

- `extraction-probe` builds the reference document, runs the extractor once and prints one `key=value` line (`probe=1`).
  Options: `--document <name>`, `--file <path>`, `--selftest-allocate <MiB>`.
- `ExtractionProbeSupport` holds the reference document generator and program. The root package's tests pin the same bytes by
  length and FNV-1a digest, as do this package's (`ProbeWorkloadTests`); the constants must change together.
- `Tests/ExtractionProbeTests/ProbeBudget.swift` is the one file holding the ceilings and how they were calibrated.

The metric is the peak resident size in bytes (`ru_maxrss` on macOS; `VmHWM` on Linux, where `ru_maxrss` is inherited across
`exec`). `delta` is the whole job from before the document is built; `run_delta` is the extractor's own growth with the input
held. Release asserts the minimum of five runs; debug records the figure and asserts only a sanity bound. iOS and visionOS cannot
spawn processes, and this package is not built for them.
