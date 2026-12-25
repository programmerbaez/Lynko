#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 5 -parse-as-library Identity.swift Persistence.swift tests/persistence.swift -framework AppKit -framework Security -lsqlite3 -o "$tmp/persistence-tests"
"$tmp/persistence-tests"
