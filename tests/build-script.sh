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
case "$1" in -s) echo Darwin;; -m) echo x86_64;; esac
SH
cat > "$temp/bin/cargo" <<'SH'
#!/bin/bash
echo "$*" >> "$TRACE"
if [[ "$1" == build ]]; then
  mkdir -p "$CARGO_TARGET_DIR/x86_64-apple-darwin/release"
  echo archive > "$CARGO_TARGET_DIR/x86_64-apple-darwin/release/liblynko.a"
fi
SH
cat > "$temp/bin/xcrun" <<'SH'
#!/bin/bash
echo "$*" >> "$TRACE"
case "$1" in
  lipo)
    # Monterey: input file first, then the operation and architecture list.
    [[ $# == 4 && "$2" == "$CARGO_TARGET_DIR/x86_64-apple-darwin/release/liblynko.a" && "$3" == -verify_arch && "$4" == x86_64 ]] || exit 64
    [[ "${BAD_ARCH:-0}" != 1 ]] || exit 1
    ;;
  nm)
    sed -nE 's/^.*[[:space:]]([A-Za-z_][A-Za-z0-9_]*)\(.*/\1/p' Bridge.h | while read -r s; do
      [[ "$s" == "${MISSING:-none}" ]] || echo "00000000 T _$s"
    done
    ;;
esac
exit 0
SH
for tool in sw_vers codesign; do printf '#!/bin/bash\nexit 0\n' > "$temp/bin/$tool"; done
chmod +x "$temp/bin/"*
bash "$temp/build.sh"
grep -q 'build --release --locked --target x86_64-apple-darwin' "$TRACE"
grep -q 'liblynko.a.*-framework SwiftUI' "$TRACE"
: > "$TRACE"
if MISSING=job_snapshot bash "$temp/build.sh"; then echo "ERROR: aceptó una FFI incompleta"; exit 1; fi
! grep -q 'swiftc -swift-version' "$TRACE"
: > "$TRACE"
if BAD_ARCH=1 bash "$temp/build.sh"; then echo "ERROR: aceptó una arquitectura incorrecta"; exit 1; fi
! grep -q 'swiftc -swift-version' "$TRACE"
echo "OK: orden de lipo, rutas con espacios, rechazo de arquitectura incorrecta y FFI incompleta"
