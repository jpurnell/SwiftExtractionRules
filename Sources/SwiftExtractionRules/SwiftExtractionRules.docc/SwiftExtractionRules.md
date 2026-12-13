# ``SwiftExtractionRules``

A bounded, closed extraction language: rules are data that a small interpreter evaluates over JSON.

## Overview

A rule set maps a platform's JSON responses to a fixed-shape record, or to a named failure. It cannot run code,
cannot contact a host the app did not pin, and cannot use more than the consumer's stated time and memory.

This catalogue is a placeholder until the first types land; the design is in the project's companion repository.
