# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- The package scaffold.
- `BoundedJSON`: a strict, iterative, linear-time RFC 8259 reader with limits on bytes, depth, nodes, string length
  and number length, document-order objects, and a duplicate-member policy (`lastWins` or `reject`).
- `JSONValue` and `JSONNumber`: parsed JSON with ordered members; numbers keep their literal text (at most 128 characters: a valid JSONTestSuite file has an 82-character number, so the cap is above it).
- `ExtractionLimits` (consumer-set; JSON depth is clamped to 512), `ExtractionFailure` and `ExtractionRejection`.
- Phase 2a, the language without an evaluator: `Program`, `ExtractionExpression`, `ExtractionPredicate`, `ExtractionNumber`, `Literal` (the closed
  vocabulary of 39 operators), `Schema`, `ExtractedValue`, `GoldenCase`; strict decoding from bytes
  (`Program(parsing:limits:)`, duplicate members refused) and through `Decodable` (both share one decoding function over
  `JSONValue`, which is now `Codable`); a canonical `Program.encoded()`.
- The static type system (kind and cardinality) and the validator, `Extractor(_:schema:signals:limits:golden:)`, with
  `outputDoesNotMatchSchema(path:)` paths such as `items[].url`. Golden cases are stored, not run.
- `ExtractionFailure.signal(_:)`; `ExtractionLimits.programBytes` (256 KiB) and `.parseExpansions` (2).
- `WritingExtractionRules`: the specification of every operator, with fourteen recorded decisions, the fuel cost table and a
  complete worked program; and its executable form, 318 hand-computed cases in `Tests/.../Fixtures/Semantics`.
- Tests: the JSONTestSuite `y_` and `n_` files (MIT, vendored with its licence), exact-boundary, hostile-input,
  seeded property, performance and memory tests.
