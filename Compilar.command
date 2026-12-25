#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")"
LOG="$PWD/Compilacion.log"
exec > >(tee "$LOG") 2>&1
trap 'status=$?; echo "ERROR: compilación fallida (código $status, línea ${BASH_LINENO[0]:-?}). Registro: $LOG"; exit "$status"' ERR
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/opt/local/bin:/opt/local/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH"
export MACOSX_DEPLOYMENT_TARGET=12.7.6
[[ "$(uname -s)" == Darwin ]] || { echo "ERROR: se requiere macOS."; exit 1; }
for tool in xcrun swiftc cargo rustc perl plutil codesign otool; do
  command -v "$tool" >/dev/null 2>&1 || { echo "ERROR: falta la dependencia obligatoria: $tool"; exit 1; }
done
[[ -s VERSION && -s Info.plist && -s Bridge.h ]] || { echo "ERROR: faltan VERSION, Info.plist o Bridge.h."; exit 1; }
version="$(tr -d '[:space:]' < VERSION)"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "ERROR: VERSION no usa MAJOR.MINOR.PATCH."; exit 1; }
plist_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Info.plist)
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)
[[ "$plist_version" == "$version" ]] || { echo "ERROR: VERSION ($version) no coincide con Info.plist ($plist_version)."; exit 1; }
[[ "$bundle_id" == "dev.baez.Lynko" ]] || { echo "ERROR: Bundle Identifier histórico inesperado: $bundle_id"; exit 1; }
[[ "$minimum" == "12.7.6" ]] || { echo "ERROR: sistema mínimo inesperado: $minimum"; exit 1; }
sw_vers
swift_output="$(xcrun swiftc --version)"
printf '%s\n' "$swift_output"
swift_major="$(printf '%s\n' "$swift_output" | sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\1/p' | head -1)"
swift_minor="$(printf '%s\n' "$swift_output" | sed -nE 's/.*Swift version ([0-9]+)\.([0-9]+).*/\2/p' | head -1)"
[[ -n "$swift_major" && ( "$swift_major" -gt 5 || ( "$swift_major" -eq 5 && "$swift_minor" -ge 7 ) ) ]] || { echo "ERROR: se requiere Swift 5.7 o posterior."; exit 1; }
sdk="$(xcrun --show-sdk-version)"
[[ "$sdk" =~ ^[0-9]+\.[0-9]+ ]] || { echo "ERROR: no se pudo determinar el SDK macOS."; exit 1; }
echo "SDK macOS: $sdk · mínimo: $minimum"
arch="$(uname -m)"
case "$arch" in
  x86_64) target=x86_64-apple-darwin; swift_target=x86_64-apple-macosx12.7.6 ;;
  arm64) target=aarch64-apple-darwin; swift_target=arm64-apple-macosx12.7.6 ;;
  *) echo "ERROR: arquitectura no admitida: $arch"; exit 1 ;;
esac
rust_host="$(rustc -vV | sed -n 's/^host: //p')"
[[ "$rust_host" == "$target" ]] || { echo "ERROR: Rust host $rust_host no coincide con $target. Instala el toolchain nativo."; exit 1; }
echo "Arquitectura objetivo: $arch ($target)"
export CARGO_TARGET_DIR="$PWD/target"
rustfmt --edition 2021 --check build.rs src/bin/lynko.rs
cargo test --locked
cargo clippy --locked --all-targets -- -D warnings
bash tests/manifest-validation.sh
bash tests/database-backup.sh
bash tests/doctor-safety.sh
cargo build --release --locked --target "$target" --lib --bin lynko
lib="$CARGO_TARGET_DIR/$target/release/liblynko.a"
cli="$CARGO_TARGET_DIR/$target/release/lynko"
[[ -s "$lib" && -x "$cli" ]] || { echo "ERROR: faltan artefactos Rust."; exit 1; }
xcrun lipo "$lib" -verify_arch "$arch"
xcrun lipo "$cli" -verify_arch "$arch"
LYNKO_CLI="$cli" bash tests/cli.sh
ffi_symbols="$(sed -nE 's/^.*[[:space:]]([A-Za-z_][A-Za-z0-9_]*)\(.*/\1/p' Bridge.h)"
[[ -n "$ffi_symbols" ]] || { echo "ERROR: Bridge.h no contiene declaraciones FFI."; exit 1; }
ffi_link_flags=()
while IFS= read -r symbol; do ffi_link_flags+=(-Xlinker -u -Xlinker "_$symbol"); done <<< "$ffi_symbols"
app="dist/Lynko.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/cli"
cp Info.plist "$app/Contents/Info.plist"
cp Resources/* "$app/Contents/Resources/"
[[ -s "$app/Contents/Resources/Lynko.icns" ]] || { echo "ERROR: icono ausente."; exit 1; }
for resource in apply-update.sh prepare-update.sh releases.pl database.sh; do
  [[ -s "$app/Contents/Resources/$resource" ]] || { echo "ERROR: recurso faltante: $resource"; exit 1; }
done
xcrun swiftc -swift-version 5 -parse-as-library -O -target "$swift_target" -import-objc-header Bridge.h Lynko.swift Tools.swift Panels.swift Catalog.swift Mail.swift Persistence.swift Identity.swift Updates.swift PHPResolver.swift RuntimeEnvironment.swift ProjectManifest.swift ServiceDatabase.swift DoctorMonitor.swift MenuBar.swift Commands.swift DesignSystem.swift Design.swift -framework UserNotifications -framework WebKit "$lib" -framework SwiftUI -framework AppKit -framework Security -framework SystemConfiguration -liconv -lsqlite3 "${ffi_link_flags[@]}" -o "$app/Contents/MacOS/Lynko"
cp "$cli" "$app/Contents/Resources/cli/lynko"
cli="$app/Contents/Resources/cli/lynko"
gui="$app/Contents/MacOS/Lynko"
[[ -x "$gui" && -x "$cli" ]] || { echo "ERROR: faltan ejecutables GUI o CLI."; exit 1; }
if cmp -s "$gui" "$cli"; then echo "ERROR: el ejecutable gráfico fue reemplazado por la CLI."; exit 1; fi
[[ "$("$cli" --version)" == "lynko $version" ]] || { echo "ERROR: la CLI empaquetada no responde correctamente."; exit 1; }
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")" == Lynko ]] || { echo "ERROR: CFBundleExecutable no apunta a Lynko."; exit 1; }
echo "OK: ejecutables GUI y CLI separados (compatible con APFS/HFS+ sin distinción de mayúsculas)."
echo "Enlace Swift y símbolos FFI verificados."
/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" | grep -Fx "$bundle_id"
/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist" | grep -Fx "$version"
/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$app/Contents/Info.plist" | grep -Fx "$minimum"
xcrun lipo "$app/Contents/MacOS/Lynko" -verify_arch "$arch"
xcrun lipo "$cli" -verify_arch "$arch"
otool -L "$app/Contents/MacOS/Lynko"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
echo "OK: Lynko $version · $arch · macOS $minimum · firma ad hoc verificada."
if [[ "${LYNKO_PACKAGE:-${FARO_PACKAGE:-0}}" != 1 ]]; then open "$app"; fi
