# SwiftExtractionRules

A bounded, closed extraction language: rules are **data** that a small interpreter evaluates over JSON to produce a
fixed-shape record or a named failure. It cannot run code, cannot contact a host the app did not pin, and cannot use
more than a stated amount of time or memory, whatever the rules say.

**Status: pre-release, Phase 1.** Built: the bounded JSON reader (`BoundedJSON`), `ExtractionLimits` and the failure
vocabulary. Not built yet: the expression language, validator and evaluator. The design is `project/plans/proposals/ExtractionRules.md`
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
