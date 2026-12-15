# Changelog

This package is test-only and unversioned; its notes follow the library's [CHANGELOG](../CHANGELOG.md).

## [Unreleased]

### Added
- The probe, its reference workload and the budget test (release: `run_delta` under 40 MB, `delta` under 50 MB, the minimum of five
  fresh-process runs). On Linux the metric is `VmHWM`, because `ru_maxrss` is inherited across `exec`.
