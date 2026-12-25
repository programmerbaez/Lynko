#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."
build=Compilar.command
package=Empaquetar.command
[[ -f "$build" && -f "$package" ]]
grep -Fq 'cp "$cli" "$app/Contents/Resources/cli/lynko"' "$build"
grep -Fq 'gui="$app/Contents/MacOS/Lynko"' "$build"
grep -Fq 'cli="$app/Contents/Resources/cli/lynko"' "$build"
grep -Fq 'Contents/Resources/cli/lynko' "$package"
! grep -Fq 'Contents/MacOS/lynko' "$package"
grep -Fq 'CFBundleExecutable' "$package"
grep -Fq 'cmp -s Lynko.app/Contents/MacOS/Lynko Lynko.app/Contents/Resources/cli/lynko' "$package"
echo "OK: bundle layout, GUI/CLI separation and packaging paths"
