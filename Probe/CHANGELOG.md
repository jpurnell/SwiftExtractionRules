# Changelog

This package is test-only and unversioned; its notes follow the library's [CHANGELOG](../CHANGELOG.md).

## [Unreleased]

### Changed
- The probe and its test are built on SwiftResourceMeter (by path, `../../SwiftResourceMeter`, until it is tagged) and its runner.
  The hand-written `Meter.swift`, the `probe=1` line, `ProbeLauncher` and `ProbeBudget.swift` are removed; the budget is declared in
  `../resource-budget.json` and the test reads it. New: CPU time asserted with relative ceilings, the failed-extraction case
  (`--file` with a broken snapshot is `outcome=failure` and fails the budget), and a test that pins the declared memory ceilings to
  the numbers the probe has always asserted. The harness-failure test is gone: the runner owns and tests that.

- The probe adds its time reference with `ResourceMeasurement.adding(extras:)` and `TimeReference.extras` instead of rebuilding the
  measurement through the public initialiser; the test reads it with `timeReference` and evaluates with no `reference:` argument, so
  each run is compared with the reference it measured itself (before, the quietest run's was used for all). Needs the meter commit
  that adds those APIs.

### Added
- The probe, its reference workload and the budget test (release: `run_delta` under 40 MB, `delta` under 50 MB, the minimum of five
  fresh-process runs). On Linux the metric is `VmHWM`, because `ru_maxrss` is inherited across `exec`.
