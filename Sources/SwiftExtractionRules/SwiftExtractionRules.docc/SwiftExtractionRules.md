# ``SwiftExtractionRules``

A bounded, closed extraction language: rules are data that a small interpreter evaluates over JSON.

## Overview

A rule set maps a platform's JSON responses to a fixed-shape record, or to a named failure. It cannot run code,
cannot contact a host the app did not pin, and cannot use more than the consumer's stated time and memory.

The package is the foundation everything else rests on, and the language itself: a strict, bounded JSON reader,
the limits it obeys, the failure vocabulary, the vocabulary of the language as types (``Program``, ``ExtractionExpression``,
``ExtractionPredicate``, ``ExtractionNumber``), the static semantics, the validator and the evaluator, ``Extractor``
(`run` evaluates a document; creating one runs the consumer's golden cases).
<doc:WritingExtractionRules> is the specification, and `Tests/SwiftExtractionRulesTests/Fixtures/Semantics/` is that
specification as executable cases, every one of which the evaluator satisfies.

Rules also parameterise the two actions with side effects, reading a loaded page and calling an endpoint, which stay fixed
code in the consumer: a ``PageRecipe`` for the page, a ``FetchRecipe`` for the endpoint, checked by ``RecipeValidator``, and a
fixed collector script, ``PageCollector``. Everything a program reads is then one JSON value, the snapshot of a page or the
body of a response. The host a request goes to is pinned in the consumer's code and is never in the rules.

Every limit, fuel included, is chosen by the consumer and never by rules.

## Stability

From 1.0.0 the language is fixed for all of 1.x: a rule set that runs on 1.0 runs the same on every later 1.y, and new
operators and recipe members arrive additively, refused by an older consumer with a typed ``ExtractionRejection``. The
Swift API is source-stable, except that enums such as ``ExtractionRejection`` and ``ExtractionFailure`` may gain cases in a
minor release, so a `switch` over them needs a `default` (or `@unknown default`). The defaults of ``ExtractionLimits`` are
provisional and the consumer's to set. The README's Stability section is the full statement, including what is not
promised.

## Topics

### Essentials

- <doc:WritingExtractionRules>

### The language

- ``Program``
- ``ExtractionExpression``
- ``ExtractionPredicate``
- ``ExtractionNumber``
- ``Literal``

### Checking a program

- ``Extractor``
- ``Schema``
- ``GoldenCase``
- ``ExtractedValue``

### Reading a page and calling an endpoint

- ``PageRecipe``
- ``DOMRead``
- ``ReadyCondition``
- ``FetchRecipe``
- ``RecipeValidator``
- ``PageCollector``

### Reading JSON

- ``BoundedJSON``
- ``DuplicatePolicy``
- ``JSONValue``
- ``JSONNumber``

### Limits

- ``ExtractionLimits``

### Failures

- ``ExtractionFailure``
- ``ExtractionRejection``
