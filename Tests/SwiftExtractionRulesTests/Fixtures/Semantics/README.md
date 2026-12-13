# The executable specification

Each `*.json` file is `{"format": 1, "cases": [...]}`; each case is `{name, program, parameters, input, expected}` plus
the optional `note`, `schema`, `signals`, `limits`, `programText` and `inputText`. `expected` is one of `{"value": V}`,
`{"failure": "...", "label": "..."}` or `{"rejection": "..."}`. The format is documented in full at the end of the article
`WritingExtractionRules` (in the package's DocC catalogue) and in the header comment of
`SemanticsFixtureTests.swift`, which loads these files.

Every expected result is written by hand from that article; none was produced by running the package. `catalogue.program` is
the worked program of the article, as bare program JSON.

The domain is invented and platform-neutral: a "catalogue entry" with a title and versions of a picture.
