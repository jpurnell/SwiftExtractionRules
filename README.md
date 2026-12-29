# SwiftExtractionRules

A bounded, closed extraction language: rules are **data** that a small interpreter evaluates over JSON to produce a
fixed-shape record or a named failure. It cannot run code, cannot contact a host the app did not pin, and cannot use
more than a stated amount of time or memory, whatever the rules say.

## What is here

- **The language.** A closed vocabulary of 39 operators with no regular expressions, no functions and no recursion, so
  evaluation terminates by construction, and a fuel limit on top. `Program` (strict decoding from bytes or through
  `Decodable`, canonical encoding), `ExtractionExpression`, `ExtractionPredicate`, `ExtractionNumber`, `Literal`,
  `Schema`, `ExtractedValue`, `GoldenCase`.
- **Checking and running.** `Extractor` validates a program against the consumer's schema, signals and limits, runs the
  consumer's golden cases (a rule set that fails one is refused), and evaluates a program over bytes or a parsed value
  (`run(_:parameters:)`). `measure(_:parameters:)` also reports the fuel spent, so a consumer can calibrate its limits
  from real documents.
- **The bounded reader.** `BoundedJSON`: a strict, iterative, linear-time RFC 8259 reader with limits on bytes, depth,
  nodes, string length and number length. `ExtractionLimits` holds every limit, and every limit is the consumer's.
- **The specification.** `WritingExtractionRules` in the DocC catalogue states what every operator does on every kind of
  JSON, with each decision recorded beside the alternatives that lost. Its executable form is
  `Tests/SwiftExtractionRulesTests/Fixtures/Semantics`: 331 hand-computed cases, of which the 299 value and failure
  cases are evaluated and the rest check the static rules.
- **Recipes.** The two actions with side effects, reading a loaded page and calling an endpoint, stay fixed code in the
  consumer, and rules only parameterise them. `PageRecipe`, `DOMRead` and `ReadyCondition` say what a fixed collector
  (`PageCollector.script`, a JavaScript string for a WebKit web view) reads and when the page is ready to read;
  `FetchRecipe` is a path template, query and headers whose URL is built on a host the consumer pins in code
  (`url(scheme:host:parameters:)`: percent-encoded values, host asserted), with headers checked against an allow-list
  that can never include a credential. `RecipeValidator` checks both.

## Requirements

- Swift 6.2, Swift 6 language mode. Foundation only. macOS 14, iOS 17, visionOS 1, Linux.
- Linux has the language, the reader, the validator and the evaluator. The collector script is a string on every
  platform, but it can only run in WebKit, so it is exercised on macOS, iOS and visionOS.

## Installation

```swift
dependencies: [
    .package(url: "https://github.com/jpurnell/SwiftExtractionRules.git", from: "1.0.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "SwiftExtractionRules", package: "SwiftExtractionRules"),
    ]),
]
```

The package publishes one library product and resolves one dependency (the DocC plugin).

## Usage

A program is data. This one reads the string member `title` of the input and fails with a named failure if it is absent:

```swift
import Foundation
import SwiftExtractionRules

let programText = """
{"languageVersion": 1, "parameters": [], "output":
  {"required": {"label": "title", "of": {"asString": {"of": {"member": {"of": {"input": {}}, "name": "title"}}}}}}}
"""

do {
    // Accepting a rule set: decode it strictly, then validate it against the schema, the signals and the limits.
    let program = try Program(parsing: Data(programText.utf8))
    let extractor = try Extractor(program, schema: .string, limits: ExtractionLimits())

    let value = try extractor.run(Data(#"{"title": "Hello"}"#.utf8))
    print(value)   // string("Hello")
} catch let rejection as ExtractionRejection {
    // The rule set must not be used. Keep the rules you have.
    print("refused:", rejection)
} catch let failure as ExtractionFailure {
    // The rules were fine; this document did not give a value (for example missing(label: "title")).
    print("no value:", failure)
} catch {
    print("unexpected:", error)
}
```

A rejection (`ExtractionRejection`) is thrown while a rule set is being accepted, before anything is evaluated, so a bad
update never replaces working rules. A failure (`ExtractionFailure`) is the outcome of one evaluation. Neither carries
text taken from an input document. The article `WritingExtractionRules` is the specification, with a complete worked
program.

## Stability

From 1.0.0 this package follows [semantic versioning](https://semver.org/spec/v2.0.0.html). This section says what that
promises. Where it says "fixed", changing it is 2.0 (or a new `languageVersion` for the language); where it says "may
change", a minor release may change it, and the CHANGELOG will say so.

### The language: fixed for all of 1.x

The language is versioned by the program format: `"languageVersion": 1`. **A rule set signed for 1.x runs the same on
every later 1.y.** Concretely, these are fixed:

- **The operator set and what each operator means:** the 39 operators, their operands and typing rules, and their
  behaviour on every kind of JSON as the article `WritingExtractionRules` specifies it. The 299 value and failure cases
  of the executable specification, and the digest of every case's outcome, are pinned by tests; a change to one of them
  is a breaking change and so is not made in 1.x.
- **Which failure or rejection a program gets, and where:** the failure kinds (`ExtractionFailure`) and the rejection
  kinds (`ExtractionRejection`) keep their meaning, and so do the locations they carry (`items[].url`, `ready[0].selector`,
  a rule's own labels). A program that succeeded still succeeds with the same value; one that failed with
  `missing("title")` still does. Failure precedence is evaluation order, and evaluation order is fixed.
- **What a program is charged:** the fuel cost table in the article. A 1.x release may lower the cost of something; it
  will not raise it, so a program that fits in a fuel budget keeps fitting.
- **What a valid program is:** a program that decodes and validates today decodes and validates in every 1.y under the
  same limits. The strict reading rules (a repeated member refused, `1.0` not an integer) do not loosen or tighten.

A change that makes a rule set signed for 1.x behave differently, or be refused, on a 1.y is a breaking change, whatever
the Swift API looks like. The only exception is a defect that makes a valid program unsafe, and it would be said in the
CHANGELOG.

**What may arrive in a minor release, and how a consumer notices.** New operators, new members of a recipe and new read
kinds arrive **additively**: nothing a rule set written for 1.0 uses is affected. An older consumer that is given a rule
set that uses one **refuses it with a typed rejection and keeps its current rules**; it does not guess:

| A rule set uses | An older consumer reads it as |
|---|---|
| a new operator | `ExtractionRejection.unknownOperation(name)` |
| a `languageVersion` other than 1 | `ExtractionRejection.unknownOperation("languageVersion")` |
| a new member of a page or fetch recipe | `ExtractionRejection.malformedRecipe` (strict decoding refuses any member it does not know) |
| a new kind of DOM read | `ExtractionRejection.disallowedRead(kind)` |

So support is detected by accepting: build the `Program` and the `Extractor` (and validate the recipes), and a rule set
the consumer's version cannot honour is refused there, before it is ever run. The `malformedRecipe` case cannot tell a
newer feature from a typo; a consumer that must tell them apart should compare the package version it was built against
with the one the rule set's publisher states. Refusing an unreadable rule set is the only behaviour an older consumer
has to implement, and the acceptance step already gives it.

### The Swift API: source-stable for all of 1.x

The name, signature and conformances of every public declaration at the 1.0.0 tag (23 top-level types, one module, one
library product, extending nothing in the standard library or Foundation) are fixed. Nothing on that list is removed or
changed in 1.x. 1.1.0 added one top-level type (`DOMAttribute`, 24 in all) and removed or changed nothing; 1.0.0 stays the
one baseline, and each release is also diffed against its predecessor. A release checks this with
`swift package diagnose-api-breaking-changes v1.0.0` (the tag is spelled `v1.0.0`), which also reports a new
enum case as breaking; the exceptions are below, and anything else it reports is a defect.

**May change in a minor release.** The enums `ExtractionRejection` and `ExtractionFailure` (and the other public enums:
`ExtractedValue`, `Schema`, `JSONValue`, `DOMRead.Kind`, `DOMAttribute` and the rest) are not frozen: a minor release may add a case to
any of them, because the language can grow additively. A `switch` over one therefore **must end in `default`** or, if it
lists every case, in `@unknown default`:

```swift
import SwiftExtractionRules

func describe(_ rejection: ExtractionRejection) -> String {
    switch rejection {
    case .unknownOperation(let name): return "uses \(name), which this version does not know"
    case .malformedProgram, .malformedRecipe: return "not readable"
    default: return "refused"
    }
}
```

Both forms were checked, not assumed, on Swift 6.4 with a library enum from a source-built SwiftPM dependency:
`@unknown default` on a `switch` that lists every case compiles with **no warning**; when a case is later added, that
same `switch` is a **warning** ("switch must be exhaustive"), not an error, so a consumer that builds with warnings as
errors sees the new case at once. A `switch` with no `default` at all compiles today and **stops compiling** when a case
is added. An ordinary `default` is silent when a case is added, and is itself a warning ("default will never be
executed") if the `switch` already lists every case. New types, methods and parameters with default values are additive
as well.

Names such as `Literal`, `Schema` and `JSONValue` are generic and may collide with a consumer's own; module-qualify
(`SwiftExtractionRules.Schema`) where they do. They are not renamed.

### `ExtractionLimits` defaults: provisional, and the consumer's to set

Every limit is chosen by the consumer and never by a rule set. The defaults are ceilings chosen to be safe, not estimates
of a typical input, and they are **provisional**. They were checked on a real device against real pages (an app that polls
a platform's post, embed and story pages in a web view):

| Limit (default) | Measured on real pages |
|---|---|
| `inputBytes` 8 MiB | snapshots from 21 KB to 1.15 MB |
| `fuel` 1,500,000 | 305 to 114,464 |
| `jsonDepth` 64 | 21 |
| Share-extension memory | a 220 MiB ceiling on the measured device; peak 17.8 MB |
| Worst-case 8 MiB input, in a fresh process | about 34.8 MB of growth, against a 40 MB budget |

What this package promises about them, and nothing more:

- **They may be recalibrated in a minor release**, and every change to a default is an entry in the CHANGELOG.
- **The program-structure defaults are floors for all of 1.x** (`programBytes` 256 KiB, `programNodes` 2,000,
  `programDepth` 24, `iterationNesting` 3, `parseExpansions` 2, and the string limits `stringBytes` 64 KiB and
  `inputStringBytes` 4 MiB): they may be raised, never lowered, so a valid program stays valid under the defaults.
- **The input-side defaults are not lowered below what was measured.** `inputBytes`, `jsonNodes`, `jsonDepth` and `fuel`
  may be lowered only to a value that still exceeds the measurements above, and only with a CHANGELOG entry. This is the
  most that can honestly be promised: whether a given signed program needs more than the measured figures on a page
  nobody measured is not something this package can know, so **a consumer that must be sure sets its limits
  explicitly** (`ExtractionLimits()` with the fields it needs; `Extractor.measure` gives the fuel of its real documents).

### The recipes and the collector

- **`PageCollector.script` and the snapshot** it returns (`path`, `blocks`, `scripts`, `dom`, and `truncated` only when a
  cap was hit) are fixed in shape, and so are its caps (256 matches per selector, 4 MiB per string, 8 MiB per snapshot):
  a program written against the snapshot of 1.0 reads the snapshot of every 1.y. The script's text is not promised, only
  its behaviour: it runs nothing from the page, never returns a cut string, and returns JavaScript `null` while a page
  is not ready.
- **Readiness** is `PageRecipe.ready`: a list of one to eight `ReadyCondition`s, any one of which makes the page ready,
  evaluated in order. **A single-object `ready` is refused** (`ExtractionRejection.obsoleteReadyForm`), and stays refused.
  A condition is exactly one of a `selector` (with an optional `contains` template) or a `pathPrefix`.
- **What recipes can ask for** is fixed: the selector language, the read kinds (`text`, `textWithLineBreaks`, `src`,
  `href`, `content`, `value`, `videoWidth`, `videoHeight`, and from 1.1.0 `attribute` and `attributeList`, which name one of
  `src`, `href`, `content`, `value`, `content-href`, `srcset`, `width`, `height`), the header allow-list rules, the list of headers that can
  never be sent, and the rule that the consumer pins the host.

### Platforms

The language, the reader, the validator and the evaluator are tested on macOS, Linux, iOS and visionOS. The WebKit parts
(the collector script run against pages) are tested on macOS and the iOS simulator and exist only where WebKit does. On
Linux there is no collector to run; the language and the evaluator are all of it.

### What is not part of the published surface

- **`Probe/`** is a separate package for measuring memory and time in a fresh process. It is not a product of this package,
  nothing depends on it, and it is unversioned.
- **The tests and the fixtures** are not API.

### What is not promised

- **Timing.** Figures such as 28 to 40 ns per unit of fuel, or about one second to run the default fuel out in a release
  build, are measurements, not guarantees.
- **Memory beyond the stated budgets.** The 40 MB budget for the worst-case 8 MiB input is tested in a fresh process
  by `Probe/`; no other memory figure is promised, and a debug build, another platform or another allocator may differ.
- **Behaviour on pages nobody measured.** The measurements above are of real pages from one app on one device. They say
  the defaults are comfortable for those pages, not for yours.
- **Any platform's page structure.** What a site serves today, and the readiness conditions and selectors that read it,
  are the rule author's business and change without notice. Instagram's page structure, or any other site's, is
  not something this package can promise anything about; keeping a program for a site current as the site changes is what
  shipping rules as data is for.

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
product of its package; its test spawns a process through the meter's runner (which uses `swift-process-kernel`), and SwiftPM resolves a manifest's
dependencies for every consumer. A public library should publish one product and resolve one dependency (the DocC plugin),
so the probe reaches the library by path from its own package. Nothing depends on it.

Because it is outside `swift test`, it is easy to forget: **run it before tagging a release** and record the figures with the
release notes.

```bash
scripts/run-probe.sh                                           # release tests, then the one result line
swift run -c release --package-path Probe extraction-probe --file snapshot.json   # a real snapshot (path never printed)
swift run -c release --package-path Probe extraction-probe --selftest-allocate 64 # validate the meter
```

`extraction-probe` is built on SwiftResourceMeter (a version dependency of `Probe/`
only, `from: "1.0.0"`; this package gains no dependency). It builds the reference document (8 MiB of
platform-shaped JSON), runs the extractor once and prints **one** result line (`meter=1`, the meter's format). The metric is the
peak resident size (`ru_maxrss` on macOS, `VmHWM` on Linux), read before the document is built, after it is built and after the run;
it is a high-water mark, so a delta is the growth of the peak, the right figure for a peak budget. `delta` is the whole job (input
included); `runDelta` is the extractor's own growth with the input already held. The line also carries the process's CPU and wall
time, a cross-check reading, the fuel used and the time reference measured around the run.

**The budget is declared as data, in `resource-budget.json` at the repository root** (id `extraction.realistic-8mib`), and the
probe's test reads it: five fresh runs, the **minimum** against each ceiling for the build configuration. In release `runDelta`
under 40 MB and `delta` under 50 MB; in debug `delta` under 120 MB (a sanity bound). The time ceilings are **relative** (CPU time
of the whole probe run, as a multiple of the reference workload measured in the same process), so no absolute time is asserted;
how all of them were calibrated is in `Probe/README.md`. The probe has its own copy of the reference document generator; this
package's tests and the probe's tests both pin its length and digest, so drift in either fails.

## License

MIT — see [LICENSE](LICENSE).
