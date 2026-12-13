# ``SwiftExtractionRules``

A bounded, closed extraction language: rules are data that a small interpreter evaluates over JSON.

## Overview

A rule set maps a platform's JSON responses to a fixed-shape record, or to a named failure. It cannot run code,
cannot contact a host the app did not pin, and cannot use more than the consumer's stated time and memory.

What exists so far is the foundation everything else rests on: a strict, bounded JSON reader, the limits it obeys,
and the failure vocabulary. The language, validator and evaluator are not built yet.

Every limit, fuel included, is chosen by the consumer and never by rules.

## Topics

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
