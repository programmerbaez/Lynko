#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 ProjectManifest.swift tests/manifest-validation.swift -o "$tmp/manifest-tests"
"$tmp/manifest-tests"
