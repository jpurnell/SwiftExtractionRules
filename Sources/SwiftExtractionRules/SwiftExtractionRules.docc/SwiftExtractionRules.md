# ``SwiftExtractionRules``

A bounded, closed extraction language: rules are data that a small interpreter evaluates over JSON.

## Overview

A rule set maps a platform's JSON responses to a fixed-shape record, or to a named failure. It cannot run code,
cannot contact a host the app did not pin, and cannot use more than the consumer's stated time and memory.

What exists so far is the foundation everything else rests on, and the language itself: a strict, bounded JSON reader,
the limits it obeys, the failure vocabulary, the vocabulary of the language as types (``Program``, ``ExtractionExpression``,
``ExtractionPredicate``, ``ExtractionNumber``), the static semantics, the validator and the evaluator, ``Extractor``
(`run` evaluates a document; creating one runs the consumer's golden cases).
<doc:WritingExtractionRules> is the specification, and `Tests/SwiftExtractionRulesTests/Fixtures/Semantics/` is that
specification as executable cases, every one of which the evaluator satisfies.

Every limit, fuel included, is chosen by the consumer and never by rules.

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
