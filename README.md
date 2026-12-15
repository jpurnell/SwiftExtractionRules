# SwiftExtractionRules

A bounded, closed extraction language: rules are **data** that a small interpreter evaluates over JSON to produce a
fixed-shape record or a named failure. It cannot run code, cannot contact a host the app did not pin, and cannot use
more than a stated amount of time or memory, whatever the rules say.

**Status: pre-release, Phase 4.** Built: the bounded JSON reader (`BoundedJSON`), `ExtractionLimits`, the failure
vocabulary, the language as types (`Program`, `ExtractionExpression`, `ExtractionPredicate`, `ExtractionNumber`, `Schema`),
strict decoding (bytes or `Decodable`), the static type checker, the validator and the **evaluator** (`Extractor`:
`run(_:parameters:)` over bytes or a parsed value, golden cases run at acceptance), the specification of every operator
(`WritingExtractionRules` in the DocC catalogue) and its executable form (`Tests/.../Fixtures/Semantics`, 331 hand-computed
cases, all 299 value and failure cases passing). The default fuel is calibrated (1,500,000). Strings have two limits: `inputStringBytes` (4 MiB, so the default limits read any page snapshot) for input values, and `stringBytes` (64 KiB) for program literals, member names and every string a rule emits. **Recipes (Phase 4):** the two
actions with side effects stay fixed code and rules only parameterise them. `PageRecipe` and `DOMRead` say what a fixed
collector reads from a loaded page (`PageCollector.script`, a JavaScript string for WebKit consumers, tested in WebKit on macOS and
the iOS simulator); `FetchRecipe` is a path template, query and headers whose URL is built on a host the consumer pins in code
(`url(scheme:host:parameters:)`, percent-encoded values, host asserted) with headers checked against an allow-list that can never
include a credential; `RecipeValidator` is the one validator for both. **Phases 3b and 3c (unreleased):** an optional readiness
list on `PageRecipe` (`ready`: one to eight `ReadyCondition`s, **any one of which** makes the page ready, evaluated in order; each is
either a `selector` with an optional plain substring with `{name}` placeholders, or a `pathPrefix`, a plain case-sensitive prefix test on
the page's path that reads no DOM), so that a polling web view reader gets `null` from the collector until a late-hydrating page, a login
page or a video-only page is ready, with the placeholders filled from `PageCollector.arguments(for:parameters:)`; and two property reads,
`videoWidth` and `videoHeight`. In 3c `ready` changed from one condition to a list: a breaking change before 1.0, and the old single-object
form is refused by decoding. Not built yet: the integration with the delivery package
(a later phase). The design is `project/plans/proposals/ExtractionRules.md` in the private companion repository,
`SwiftExtractionRules-project`.

## Requirements

- Swift 6.2, Swift 6 language mode. Foundation only. macOS 14, iOS 17, visionOS 1, Linux.

## Building and testing

```bash
swift build
swift test
```

After cloning, run `./scripts/bootstrap.sh` once to enable the commit hooks.

## Development: the memory probe

Memory is budgeted in a **fresh process**, because an in-suite measurement reads near zero: earlier tests grow the heap and the
allocator keeps the freed pages. The probe lives in the separate package `Probe/` (not part of this package's manifest), and
**the root `swift test` does not run it**. Why: the probe is an executable, and SwiftPM publishes every executable target as a
product of its package; its test spawns a process through `swift-process-kernel`, and SwiftPM resolves a manifest's test-only
dependencies for every consumer. A public library should publish one product and resolve one dependency (the DocC plugin), so
the probe reaches the library by path from its own package, as `SwiftSignedRules/IntegrationTests` does. Nothing depends on it.

Because it is outside `swift test`, it is easy to forget: **run it before tagging a release** and record the figures in the
session summary.

```bash
scripts/run-probe.sh                                           # release tests, then the one result line
swift run -c release --package-path Probe extraction-probe --file snapshot.json   # a real snapshot (path never printed)
swift run -c release --package-path Probe extraction-probe --selftest-allocate 64 # validate the meter
```

`extraction-probe` builds the reference document (8 MiB of platform-shaped JSON), runs the extractor once and prints **one**
`key=value` result line (`probe=1` is the format version). The metric is the peak resident size (`ru_maxrss`, normalised to
bytes: the kernel reports bytes on macOS and kilobytes on Linux), read before the document is built and after the run; it is a
high-water mark, so a delta is the growth of the peak, the right figure for a peak budget. `delta` is the whole job (input
included); `run_delta` is the extractor's own growth with the input already held. A second reading (the Darwin
physical-footprint peak, or `VmHWM` on Linux) is printed as `xcheck_*`. The test launches the probe as a child process five times
and asserts the **minimum** against the ceilings in `Probe/Tests/ExtractionProbeTests/ProbeBudget.swift` (the one file holding
them, with how they were calibrated): in release `run_delta` under 40 MB and `delta` under 50 MB; in debug the figure is recorded
and only a sanity bound is asserted. The probe has its own copy of the reference document generator; this package's tests and the
probe's tests both pin its length and digest, so drift in either fails.

## License

MIT — see [LICENSE](LICENSE).
