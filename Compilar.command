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
target="$arch-apple-darwin"
if [[ "$arch" == arm64 ]]; then target=aarch64-apple-darwin; fi
lib="target/$target/release/libfaro.a"
if [[ "$arch" == x86_64 && -f Intel/libfaro.a.gz && "${FARO_REBUILD:-0}" != 1 ]]; then
  mkdir -p target/Intel
  gzip -dc Intel/libfaro.a.gz > target/Intel/libfaro.a
  (cd target/Intel && shasum -a 256 -c ../../Intel/SHA256SUMS)
  lib=target/Intel/libfaro.a
elif [[ "$arch" == x86_64 && -f Intel/libfaro.a && "${FARO_REBUILD:-0}" != 1 ]]; then
  (cd Intel && shasum -a 256 -c SHA256SUMS)
  lib=Intel/libfaro.a
elif command -v cargo >/dev/null; then
  cargo test --locked
  cargo build --release --locked --target "$target"
else
  echo "Instala Rust con Cargo desde https://rustup.rs"; exit 1
fi
app="dist/Lynko.app"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp Resources/* "$app/Contents/Resources/"
test -s "$app/Contents/Resources/Lynko.icns"
xcrun swiftc -swift-version 5 -parse-as-library -O -target "$arch-apple-macosx12.7" -import-objc-header Bridge.h Lynko.swift Tools.swift Panels.swift Catalog.swift Mail.swift Persistence.swift Updates.swift PHPResolver.swift MenuBar.swift Commands.swift DesignSystem.swift Design.swift -framework UserNotifications -framework WebKit "$lib" -framework SwiftUI -framework AppKit -framework Security -framework SystemConfiguration -liconv -lsqlite3 -o "$app/Contents/MacOS/Lynko"
codesign --force --sign - "$app"
codesign --verify "$app"
if [[ "${FARO_PACKAGE:-0}" != 1 ]]; then open "$app"; fi
