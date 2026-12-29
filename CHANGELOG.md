# Changelog

All notable changes to this project are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- Dev-only, no change to the library, its API or its manifest: the nested `Probe/` package now measures with
  SwiftResourceMeter instead of its own hand-written meter (`Meter.swift`, the
  `probe=1` line and `ProbeLauncher` are gone; the line is the meter's `meter=1`, and the test launches the probe through the
  meter's runner). The budget is declared as data in `resource-budget.json` (id `extraction.realistic-8mib`) and the test reads it:
  the memory ceilings are unchanged (release `runDelta` under 40 MB and `delta` under 50 MB; debug `delta` under 120 MB), and the
  probe now also asserts CPU time with **relative** ceilings (a multiple of a reference workload measured in the same process:
  8 in release, 410 in debug, about three times the largest of 80 runs). `Probe/` reaches the meter at its
  released tag (`.package(url: "https://github.com/jpurnell/SwiftResourceMeter.git", from: "1.0.0")`); this package's
  `Package.swift` is untouched.
- Tests only; no change to the library or its API. The four time assertions (the reference workload's and the dearest
  unit's time per unit of fuel, and the 8 MiB parse and read-and-evaluate times) were absolute wall-clock bounds, and
  failed spuriously when the machine was loaded. They are now relative to a reference workload (a fixed, deterministic
  CPU loop, `TimeReference`) measured in the same process immediately before and after the operation, and both are timed
  in thread CPU time. The ceilings are about three times the largest ratio seen over 16 runs in release and in debug
  (the figures are beside each constant); the absolute times are still printed.

## [1.1.0] - Unreleased

Additive: no 1.0.0 recipe, program or signature changes meaning, encoding or spelling, and `languageVersion` stays 1.
Design: `project/plans/proposals/2026-12-29_attribute-reads.md`, whose owner's decisions and survey findings set the
allow-list.

### Added
- Two read kinds, `DOMRead.Kind.attribute` (the first match's attribute, one string or `null`) and
  `DOMRead.Kind.attributeList` (the attribute of **every** match, in document order, at most 256, an element without it
  skipped; a **native JSON array of strings** in the snapshot's `dom`, `[]` when nothing matches, never `null`).
- `DOMAttribute`, the **closed** list of names those kinds may take: `src`, `href`, `content`, `value`, `content-href`,
  `srcset`, `width`, `height`. Never admitted: names beginning `on`, `style`, `srcdoc`, `formaction`, `action`, `nonce`,
  `integrity`, `autocomplete`, `class`, `id`, `xmlns*`, `data-*`. The list is enforced three times: by decoding, by
  `RecipeValidator` and, independently, by the collector script, which returns `null` for any other name even when the
  validator was skipped; a test pins the Swift and JavaScript lists as identical.
- `DOMRead.attribute` (`DOMAttribute?`), a second `DOMRead.init(name:selector:read:attribute:excluding:)`, and
  `RecipeValidator.maximumListItems` (256, the collector's cap per selector).
- `ExtractionRejection.disallowedAttribute(_:)`: an attribute read without a name, with a name off the list or of the wrong
  type, or a name given to any other kind. The associated value is the location from the validator
  (`reads[2].attribute`) and the read's name from decoding.
- The recipe JSON read gains one **optional** member, `attribute`, written only when present, so every recipe that does not
  use the new kinds encodes byte for byte as in 1.0.0. A 1.0.0 library meets a recipe that uses it as `malformedRecipe`
  and so keeps its current rules.

### Changed
- `DOMRead.Kind.isAttribute` is true for the two new kinds, so the existing rule that an attribute read carries no
  `excluding` covers them (`disallowedRead`, as before). `DOMRead.Kind.allCases.count` is now 10 (the assertion in
  `ReadyConditionTests` was 8): an enum gaining cases is the documented minor-release change, not a break.
- The README and this file's link references now spell the tag `v1.0.0`, which is what the tag is called.

## [1.0.0] - 2026-12-15

The first release. What 1.0.0 is: a bounded, closed extraction language (39 operators, a fuel limit, a strict bounded JSON
reader), its validator and evaluator, and the recipes through which a rule set parameterises the two actions with side
effects, reading a loaded page and calling an endpoint. Everything below was built before this release, in the order it is
listed (the entries are kept as they were written, including the changes that broke the API before there was a version to
break). What 1.0.0 adds is the promise: see Stability in the README for exactly what is fixed for 1.x (the language, its
failures and its fuel costs; the Swift API's source, except that enums may gain cases), what may change in a minor release
(the defaults of `ExtractionLimits`, with a changelog entry), how an older consumer refuses a newer rule set, and what is not
promised. The defaults were checked on a real device against real pages before release; the figures are in Stability.

### Added
- **Stability**, in the README and pointed to from the DocC catalogue: what is fixed for 1.x, what may change in a minor
  release (enum cases, the defaults of `ExtractionLimits`), how an older consumer detects a newer rule set (a typed
  rejection), and what is not promised. A usage example and the `@unknown default` guidance (compiled, and checked against a
  source-built dependency) are in the README.
- **A durable memory probe, in the separate package `Probe/`** (no change to this package's manifest: one library product, one
  dependency). `extraction-probe` measures the extractor over the reference document in a fresh process and prints one result line
  (`probe=1`): peak resident size (`ru_maxrss`, bytes) before and after, `delta`, `run_delta`, a cross-check, fuel, seconds,
  configuration, OS and architecture; `--document`, `--file` and `--selftest-allocate <MiB>` (the meter's own validation). Its
  test launches it as a child process five times through `swift-process-kernel` and asserts the minimum against the ceilings in
  `ProbeBudget.swift` (release: `run_delta` under 40 MB, `delta` under 50 MB). It is a separate package because an executable
  target is published as a product and a test dependency is resolved for consumers. **The root `swift test` does not run it:** run
  `scripts/run-probe.sh` before tagging. The in-suite tests pin the reference document and program by length and digest.

### Changed
- Documentation reconciled with the code: the article's statement that the fuel numbers are "frozen with the language
  version" now says what is promised (the cost table is fixed for 1.x, the default limits are provisional), "Calibrating the
  fuel" records the real-page measurements, and references to the private design documents were removed from the article and
  the doc comments. No code changed.
- The in-suite absolute footprint assertions (`EvaluatorMemoryTests.memory`, `PerformanceTests.memory`) moved to the probe test;
  the in-suite tests still run the workload and print their figure. The remaining time-bound comments now say they are time
  budgets that stay in the suite until the resource-budget tooling covers time.
- **BREAKING (pre-1.0, deliberate): `PageRecipe.ready` is now `[ReadyCondition]?`, an optional list of conditions any of which
  makes the page ready.** It was `ReadyCondition?`. A single condition could not say "or", and a real app's
  differential proof found two pages that a readiness recipe then waited out the timeout for: a login page (the old script
  answered at once by looking at the path) and an embed page that offers only a `<video>`. The change lands before the 1.0 API
  freeze, and the only known users are an app's own recipe files, updated in the same change. `ReadyCondition` is now
  `{ selector?, pathPrefix?, contains? }` (`selector` is optional, `init(selector:pathPrefix:contains:)`). **Wire format:** `ready`
  is an array; the old single-object form `"ready": {...}` is **refused** by strict decoding, through both routes, with the new
  `ExtractionRejection.obsoleteReadyForm` (it is not read as a list of one). The canonical encoding writes `ready` as an array in
  the given order, and a recipe without `ready` encodes byte for byte as before. The validator's locations now carry the index
  (`ready[0].selector`, `ready[1].contains`).

### Added
- Any-of readiness and the path-prefix condition. **Semantics:** the collector evaluates `ready` in list order and stops at the first condition that
  holds; it returns `null` only if none does. Exactly one of `selector` and `pathPrefix` per condition; `contains` only with
  `selector` (plain, case-sensitive, `{name}` placeholders, as before). `pathPrefix` is a plain, case-sensitive **prefix** test on
  `location.pathname` (so `/accounts/login` also matches `/accounts/loginx`), 1 to 128 characters, starting with `/`, of ASCII
  letters, digits and `_ - . ~ /`, no placeholders, and it reads **no DOM** (no `querySelectorAll`). A condition that cannot be
  evaluated (hostile selector, missing parameter, wrong type from an argument that skipped the validator) does not hold, never
  throws, and does not stop a later condition; a parameter value over 256 characters stops the selector conditions, not a path
  condition. The validator refuses an empty list (`disallowedReady("ready")`, use absence), more than 8 (`tooManyEntries("ready")`),
  neither or both of `selector` and `pathPrefix` (`disallowedReady("ready[i]")`), `contains` with `pathPrefix`, and a bad prefix
  (`disallowedReady("ready[i].pathPrefix")`). A page that is not ready still runs only the readiness selectors, makes no clone and
  builds no snapshot. `RecipeValidator.maximumReadyConditions` and `maximumPathPrefixLength`.
- Two additive collector features that a real page-polling app needed. **Readiness:** `PageRecipe.ready`, an optional
  `ReadyCondition` (`selector`, and `contains`, a plain case-sensitive substring template with at most 4 `{name}`
  placeholders, 1 to 128 printable ASCII characters). The collector returns JavaScript `null` (so a polling reader tries
  again) until at least one of the first 256 elements matched by the selector exists and contains the substring; it then
  returns exactly the snapshot it returned before. A placeholder with no value, or a parameter value over 256 characters, is
  not ready. It is tested before any cap or clone work. `PageCollector.arguments(for:parameters:)` adds a `parameters`
  argument (one JSON string, only when parameters are given; `arguments(for:)` is unchanged) and
  `PageCollector.parametersArgumentName`. `ExtractionRejection.disallowedReady(_:)` names a refused `contains`. The member is
  optional in strict decoding and omitted from the canonical encoding when absent, so every existing recipe decodes and encodes
  as before. **Property reads:** `DOMRead.Kind.videoWidth` and `.videoHeight` read the element's DOM property (not an
  attribute) as decimal text in the snapshot's `dom` (`"0"` for unloaded media, `null` for no element or a non-video);
  `DOMRead.Kind.isProperty`; exclusions on a property read are refused. Nothing was removed or changed.
- `Extractor.measure(_:parameters:)` (bytes and parsed value) and `ExtractionMeasurement`: the result together with the fuel it spent, so
  a consumer can calibrate its limits from real documents. Found necessary when a signed-rules store was integrated; additive.
- `Program.init(decoding:)`: build a program from a `JSONValue` with a typed `ExtractionRejection`, for a rules body that carries its
  program as `JSONValue` and builds it in its validation step (found in the integration with a signed-rules store: an
  unknown operator decoded through `JSONDecoder` surfaces there as an anonymous decoding error, with no reason).
- The package scaffold.
- `BoundedJSON`: a strict, iterative, linear-time RFC 8259 reader with limits on bytes, depth, nodes, string length
  and number length, document-order objects, and a duplicate-member policy (`lastWins` or `reject`).
- `JSONValue` and `JSONNumber`: parsed JSON with ordered members; numbers keep their literal text (at most 128 characters: a valid JSONTestSuite file has an 82-character number, so the cap is above it).
- `ExtractionLimits` (consumer-set; JSON depth is clamped to 512), `ExtractionFailure` and `ExtractionRejection`.
- The language, first without an evaluator: `Program`, `ExtractionExpression`, `ExtractionPredicate`, `ExtractionNumber`, `Literal` (the closed
  vocabulary of 39 operators), `Schema`, `ExtractedValue`, `GoldenCase`; strict decoding from bytes
  (`Program(parsing:limits:)`, duplicate members refused) and through `Decodable` (both share one decoding function over
  `JSONValue`, which is now `Codable`); a canonical `Program.encoded()`.
- The static type system (kind and cardinality) and the validator, `Extractor(_:schema:signals:limits:golden:)`, with
  `outputDoesNotMatchSchema(path:)` paths such as `items[].url`. Golden cases are stored, not run.
- `ExtractionFailure.signal(_:)`; `ExtractionLimits.programBytes` (256 KiB) and `.parseExpansions` (2).
- `WritingExtractionRules`: the specification of every operator, with recorded decisions, the fuel cost table and a
  complete worked program; and its executable form, 331 hand-computed cases in `Tests/.../Fixtures/Semantics`.
- Tests: the JSONTestSuite `y_` and `n_` files (MIT, vendored with its licence), exact-boundary, hostile-input,
  seeded property, performance and memory tests.
- The evaluator: `Extractor.run(_:parameters:)` over bytes or a parsed `JSONValue` (checked against the depth, node
  and string limits first); pure, deterministic, iterative `find`, fuel charged before the work it pays for, output limits
  enforced as values are built. `Extractor.init` now runs the consumer's golden cases and throws
  `ExtractionRejection.goldenCaseFailed(name:)` for the first that does not produce its expected value or failure. All 299
  `value` and `failure` cases of the executable specification pass, with exact fuel.
- Tests: hostile documents and programs, fuel exactness and monotonicity, determinism with a golden digest of every case's
  outcome (`Fixtures/Determinism/semantics.digest`), failures free of input text, seeded property tests over random programs
  grown from the typing rules, memory, and the `Decodable` route differences.

- The recipes (the privileged boundary between rules and the consumer's fixed code): `PageRecipe` and `DOMRead`
  (selectors for JSON blocks and script texts, and named reads of `text`, `textWithLineBreaks` or one of `src`, `href`,
  `content`, `value`, with exclusions); `FetchRecipe` (a path template, ordered query items and headers) with
  `url(scheme:host:parameters:)` (RFC 3986 percent-encoding of every value, dot segments and empty segments refused, the
  result asserted to be on the pinned scheme and host with no userinfo, port or fragment) and `headerFields(allowed:)`
  (never `Cookie`, `Authorization`, `Host`, `Proxy-Authorization`, `Set-Cookie`, `Content-Length`, `Transfer-Encoding`, the hop-by-hop
  names `Connection`, `Keep-Alive`, `TE`, `Trailer`, `Upgrade` and `Expect`, or a `Proxy-` or `Sec-` name, even if the consumer lists it; printable-ASCII values only); strict decoding of both
  (`init(parsing:limits:)` refuses a repeated member; `Codable`; canonical `encoded()`); `RecipeValidator`, with a documented
  selector language checked in one bounded pass (no `:has(`, `:is(`, `:where(`, no commas, at most 8 combinators, an allow-list
  of pseudo-classes); and `PageCollector`: the fixed collector script as a Swift string and `arguments(for:)`, which hands the
  recipe to the script as one JSON string. The script caps matches (256), strings (4 MiB) and the snapshot (8 MiB), never
  returns a cut string, clones before excluding, and runs nothing from the page.
- `ExtractionRejection` gains `malformedRecipe`, `disallowedRead`, `disallowedName`, `duplicateName`, `tooManyEntries`,
  `disallowedPath`, `disallowedQuery`, `disallowedHeaderValue`, `undeclaredPlaceholder`, `unsafeParameterValue` and
  `urlNotOnPinnedHost`.
- `WritingExtractionRules`: "Reading a page and calling an endpoint" (the snapshot shape, the recipes, what rules can and
  cannot do, DECISION 16: the consumer owns the host).
- Tests: known-answer percent-encoding, a seeded property test of the built URL (host, scheme, no userinfo or fragment, the
  template's segment count), every validator rule with an accept and a reject, every limit at the limit and one past,
  strict-decoding and round-trip tests, and WebKit tests of the collector on invented pages (run on macOS and the iOS
  simulator; skipped where WebKit is absent), including an end-to-end page to record test.

### Changed
- **`stringBytes` is split in two** (DECISION 17 of the article; made before 1.0, when a break was cheap). New
  `ExtractionLimits.inputStringBytes` (default 4 MiB, the page collector's cap for one item) bounds string *values* in an
  input document or a `parseJSON` document, and the strings `stringAfterKey` and `trimmed` produce (`inputTooLarge`); it is
  clamped to `inputBytes`. `stringBytes` (default 64 KiB) now bounds program literals, member names in input documents, and
  every string assembled into the output: one over it is `budgetExceeded`, where the output limits are enforced. A program can
  search a 4 MiB block and parse it, but cannot emit a 4 MiB string. The strict program reader reads a program with
  `inputStringBytes` equal to `stringBytes`, so a program is never allowed megabyte strings. A consumer that read pages by
  raising `stringBytes` to megabytes no longer needs to (and should lower it again); the collector's largest snapshot reads
  under the default limits. Semantics cases renamed and added (see the article); 299 `value` and `failure` cases.
- The language types are renamed `ExtractionExpression`, `ExtractionPredicate` and `ExtractionNumber` (they clashed with
  Foundation's `Expression` and `Predicate`). Public names freeze at 1.0.
- Default fuel 200,000 -> 1,500,000, calibrated by measurement: the reference workload (one `find` over a 500,000-node,
  8.36 MB document, 3,000 mapped items, a 1,000-record output) costs 819,408; 1,863 at 1,000 nodes and 92,123 at 50,000.
  Time is 28 to 40 ns per unit (release) and about 450 to 500 ns (debug); the dearest unit (a 64 KiB substring search or URL
  check) is about 0.6 microseconds, so running the default fuel out takes 0.89 s in a release build.
- Large operands pay for their size (DECISION 15 of the article): a member lookup in an object of `m` members costs `m / 64`
  more, a string comparison, prefix test or trim `n / 1024` more, a substring search or URL check `n / 256` more. Operands
  under the thresholds cost exactly what the per-item table says.

[Unreleased]: https://github.com/jpurnell/SwiftExtractionRules/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/jpurnell/SwiftExtractionRules/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/jpurnell/SwiftExtractionRules/releases/tag/v1.0.0
