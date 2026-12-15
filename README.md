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

## License

MIT — see [LICENSE](LICENSE).
