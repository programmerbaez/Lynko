#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Swift permits top-level statements in a file named main.swift when compiling
# multiple source files. Copy the test to that canonical entry-point name.
cp tests/manifest-validation.swift "$tmp/main.swift"
xcrun swiftc -swift-version 5 ProjectManifest.swift "$tmp/main.swift" -o "$tmp/manifest-tests"
"$tmp/manifest-tests"
