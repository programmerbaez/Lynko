#!/bin/bash
# Exercise compilation dispatch and FFI validation with mock macOS tools.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
temp="$root/Lynko con espacios"
mkdir -p "$temp"
trap 'rm -rf "$root"' EXIT
mkdir -p "$temp/bin" "$temp/Resources"
cp Compilar.command Bridge.h Info.plist "$temp/"
echo icon > "$temp/Resources/Lynko.icns"
# Use a deterministic tool PATH in mocks, not the user's installed tools.
sed 's|^export PATH=.*|export PATH="$MOCK_BIN:/usr/bin:/bin"|' "$temp/Compilar.command" > "$temp/build.sh"
export MOCK_BIN="$temp/bin"
export TRACE="$temp/trace"
export LYNKO_PACKAGE=1
cat > "$temp/bin/uname" <<'SH'
#!/bin/bash
case "$1" in -s) echo Darwin;; -m) echo "${MOCK_ARCH:-x86_64}";; esac
SH
cat > "$temp/bin/cargo" <<'SH'
#!/bin/bash
echo "$*" >> "$TRACE"
if [[ "$1" == build ]]; then
  case "${MOCK_ARCH:-x86_64}" in x86_64) target=x86_64-apple-darwin;; arm64) target=aarch64-apple-darwin;; esac
  [[ "$*" == "build --release --locked --target $target" ]] || exit 64
  mkdir -p "$CARGO_TARGET_DIR/$target/release"
  echo archive > "$CARGO_TARGET_DIR/$target/release/liblynko.a"
fi
SH
cat > "$temp/bin/xcrun" <<'SH'
#!/bin/bash
echo "$*" >> "$TRACE"
case "$1" in
  lipo)
    # Monterey: input file first, then the operation and architecture list.
    arch=${MOCK_ARCH:-x86_64}
    case "$arch" in x86_64) target=x86_64-apple-darwin;; arm64) target=aarch64-apple-darwin;; esac
    [[ $# == 4 && "$2" == "$CARGO_TARGET_DIR/$target/release/liblynko.a" && "$3" == -verify_arch && "$4" == "$arch" ]] || exit 64
    [[ "${BAD_ARCH:-0}" != 1 ]] || exit 1
    ;;
  nm)
    # Reproduce the actual Monterey failure: the old reader cannot scan
    # the newer Rust archive, even though the machine code can be linked.
    echo "Opaque pointers are only supported in -opaque-pointers mode" >&2
    exit 1
    ;;
  swiftc)
    [[ "$2" != --version ]] || exit 0
    shift
    forced=()
    while [[ $# -gt 0 ]]; do
      if [[ "$1" == -Xlinker && "${2:-}" == -u && "${3:-}" == -Xlinker && -n "${4:-}" ]]; then
        forced+=("$4")
        shift 4
      else
        shift
      fi
    done
    # Model Darwin ld -u: all declarations must be required, and an
    # absent required symbol must fail the executable link.
    while IFS= read -r s; do
      if ! printf '%s\n' "${forced[@]}" | grep -Fxq "_$s"; then
        echo "ERROR: el enlace no exige _$s" >&2
        exit 65
      fi
      if [[ "$s" == "${MISSING:-none}" ]]; then
        echo "Undefined symbol: _$s" >&2
        exit 1
      fi
    done < <(sed -nE 's/^.*[[:space:]]([A-Za-z_][A-Za-z0-9_]*)\(.*/\1/p' Bridge.h)
    ;;
esac
exit 0
SH
printf '#!/bin/bash\nexit 0\n' > "$temp/bin/sw_vers"
cat > "$temp/bin/codesign" <<'SH'
#!/bin/bash
echo "codesign $*" >> "$TRACE"
SH
chmod +x "$temp/bin/"*
for arch in x86_64 arm64; do
  : > "$TRACE"
  MOCK_ARCH="$arch" bash "$temp/build.sh"
  grep -q "swiftc -swift-version .* -target $arch-apple-macosx12.7" "$TRACE"
  grep -q 'liblynko.a.*-framework SwiftUI' "$TRACE"
  grep -q '^codesign --verify ' "$TRACE"
  if grep -q '^nm ' "$TRACE"; then echo "ERROR: usó nm sobre la biblioteca"; exit 1; fi
done
for symbol in job_snapshot mail_state; do
  : > "$TRACE"
  if MISSING="$symbol" bash "$temp/build.sh"; then echo "ERROR: aceptó una FFI incompleta"; exit 1; fi
  grep -q 'swiftc -swift-version' "$TRACE"
  if grep -q '^codesign ' "$TRACE"; then echo "ERROR: firmó tras fallo de enlace"; exit 1; fi
done
: > "$TRACE"
if BAD_ARCH=1 bash "$temp/build.sh"; then echo "ERROR: aceptó una arquitectura incorrecta"; exit 1; fi
if grep -q 'swiftc -swift-version' "$TRACE"; then echo "ERROR: intentó enlazar arquitectura incorrecta"; exit 1; fi
: > "$TRACE"
printf '#include <stdint.h>\n' > "$temp/Bridge.h"
if bash "$temp/build.sh"; then echo "ERROR: aceptó cabecera FFI vacía"; exit 1; fi
if grep -q 'swiftc -swift-version' "$TRACE"; then echo "ERROR: enlazó sin declaraciones FFI"; exit 1; fi
echo "OK: Intel y ARM64 simulados, enlace FFI obligatorio sin nm, rutas con espacios y rechazos"
