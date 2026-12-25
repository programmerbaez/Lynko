#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
exec > >(tee "Compilacion.log") 2>&1
trap 'echo "Error de compilación en la línea $LINENO. Consulta Compilacion.log"' ERR
export PATH="$HOME/.cargo/bin:/opt/local/bin:/usr/local/bin:$PATH"
[[ $(uname -s) == Darwin ]] || { echo "Se requiere macOS"; exit 1; }
xcrun --find swiftc >/dev/null || { echo "Ejecuta xcode-select --install"; exit 1; }
sw_vers
xcrun swiftc --version
export MACOSX_DEPLOYMENT_TARGET=12.7
arch=$(uname -m)
case "$arch" in
  x86_64) target=x86_64-apple-darwin ;;
  arm64) target=aarch64-apple-darwin ;;
  *) echo "Arquitectura no admitida: $arch"; exit 1 ;;
esac
# Build the exact Rust source checked out alongside Bridge.h. A checksum alone
# cannot establish compatibility of an old precompiled static library.
command -v cargo >/dev/null || { echo "Instala Rust con Cargo desde https://rustup.rs"; exit 1; }
export CARGO_TARGET_DIR="$PWD/target"
cargo test --locked
cargo build --release --locked --target "$target"
lib="$CARGO_TARGET_DIR/$target/release/liblynko.a"
test -s "$lib"
xcrun lipo -verify_arch "$arch" "$lib"
symbols=$(xcrun nm -gU "$lib")
# Check every declaration in the FFI header before invoking Swift's linker.
while IFS= read -r symbol; do
  if ! printf '%s\n' "$symbols" | awk -v name="_$symbol" '$NF == name {found=1} END {exit !found}'; then
    echo "La biblioteca Rust no exporta $symbol; revisa Bridge.h y src/lib.rs."
    exit 1
  fi
done < <(sed -nE 's/^.*[[:space:]]([A-Za-z_][A-Za-z0-9_]*)\(.*/\1/p' Bridge.h)
app="dist/Lynko.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp Resources/* "$app/Contents/Resources/"
test -s "$app/Contents/Resources/Lynko.icns"
xcrun swiftc -swift-version 5 -parse-as-library -O -target "$arch-apple-macosx12.7" -import-objc-header Bridge.h Lynko.swift Tools.swift Panels.swift Catalog.swift Mail.swift Persistence.swift Identity.swift Updates.swift PHPResolver.swift MenuBar.swift Commands.swift DesignSystem.swift Design.swift -framework UserNotifications -framework WebKit "$lib" -framework SwiftUI -framework AppKit -framework Security -framework SystemConfiguration -liconv -lsqlite3 -o "$app/Contents/MacOS/Lynko"
codesign --force --sign - "$app"
codesign --verify "$app"
if [[ "${LYNKO_PACKAGE:-${FARO_PACKAGE:-0}}" != 1 ]]; then open "$app"; fi
