#!/bin/sh
# Run the fresh-process memory probe and its budget test, in release. Safe to re-run.
#
# The root package's `swift test` does NOT run the probe: it lives in the separate package Probe/ so that the public library
# publishes no extra product and resolves no test-only dependency for consumers. That also makes it easy to forget, so run this
# before tagging a release and record the figures in the session summary.

set -eu
cd "$(git rev-parse --show-toplevel)"

swift test -c release --package-path Probe
swift build -c release --package-path Probe --product extraction-probe
echo "result line:"
"$(swift build -c release --package-path Probe --show-bin-path)/extraction-probe"
