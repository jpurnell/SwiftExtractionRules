# SwiftExtractionRules

A bounded, closed extraction language: rules are **data** that a small interpreter evaluates over JSON to produce a
fixed-shape record or a named failure. It cannot run code, cannot contact a host the app did not pin, and cannot use
more than a stated amount of time or memory, whatever the rules say.

**Status: pre-release, Phase 2a.** Built: the bounded JSON reader (`BoundedJSON`), `ExtractionLimits`, the failure
vocabulary, the language as types (`Program`, `ExtractionExpression`, `ExtractionPredicate`, `ExtractionNumber`, `Schema`), strict decoding (bytes or
`Decodable`), the static type checker and the validator (`Extractor`), the specification of every operator
(`WritingExtractionRules` in the DocC catalogue) and its executable form (`Tests/.../Fixtures/Semantics`, more than 300
hand-computed cases). Not built yet: the evaluator (`Extractor.run`) and running golden cases, which are Phase 2b. The design is `project/plans/proposals/ExtractionRules.md`
in the private companion repository, `SwiftExtractionRules-project`.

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
