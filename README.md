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
allocator keeps the freed pages. `extraction-probe` (an internal executable target, not a product; the package's products are
unchanged) builds the reference document (8 MiB of platform-shaped JSON, the generator in the internal `ExtractionProbeSupport`
target), runs the extractor once, and prints **one** result line of `key=value` pairs (`probe=1` is the format version):

```bash
swift run -c release extraction-probe                       # the reference document
swift run -c release extraction-probe --file snapshot.json  # a real captured snapshot (the path is never printed)
swift run -c release extraction-probe --selftest-allocate 64  # validate the meter against a known allocation
```

The metric is the peak resident size (`ru_maxrss`, normalised to bytes: the kernel reports bytes on macOS and kilobytes on
Linux), read before the document is built and after the run. It is a high-water mark, so a delta is the growth of the peak,
which is the right figure for a peak budget. `delta` is the whole job (input included); `run_delta` is the extractor's own
growth with the input already held. A second reading (the Darwin physical-footprint peak on macOS, `VmHWM` on Linux) is printed as `xcheck_*`.

`swift test` launches the probe as a child process five times and asserts the **minimum** against the ceilings in
`Tests/ExtractionProbeTests/ProbeBudget.swift` (the one file that holds them, with how they were calibrated): in a release
build `run_delta` under 40 MB and `delta` under 50 MB; in a debug build the figure is recorded and only a sanity bound is
asserted. On iOS and visionOS, which cannot spawn processes, the test is reported as skipped. Run `swift test -c release` for the
budget itself. The test finds the executable beside the test bundle in the build products directory and fails (never skips) if
it is not there. The test spawns through `swift-process-kernel` (bounded wait, both pipes drained), a **test-only** dependency of
`ExtractionProbeTests`: no target of the library links it, but SwiftPM resolves a manifest's test-only dependencies for consumers
too, so a consumer of this package fetches that repository (and nothing else new) during resolution. That is the cost of not
hand-writing a process runner. SwiftPM also lists `extraction-probe` as an executable product of the package, because it makes one
for every executable target; the library product is unchanged.

## License

MIT — see [LICENSE](LICENSE).
