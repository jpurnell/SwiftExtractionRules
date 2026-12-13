# JSONTestSuite fixtures

The `y_*.json` (must be accepted) and `n_*.json` (must be refused) files in this directory are copied unchanged from
Nicolas Seriot's JSONTestSuite, `test_parsing` directory: https://github.com/nst/JSONTestSuite

- Source commit: `1ef36fa01286573e846ac449e8683f8833c5b26a`
- Licence: MIT, Copyright (c) 2016 Nicolas Seriot. The full text is in the `LICENSE` file beside these files; it permits
  copying, modification and redistribution provided the copyright and permission notice are included, which they are.
- Not vendored: the `i_*` files (implementation-defined behaviour). The cases that matter to this package are pinned in
  `ImplementationDefinedTests.swift`, with the reason for each choice.

These files are test resources only and are never part of the library product.
