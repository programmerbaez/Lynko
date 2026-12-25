#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/stage"
script="$PWD/Resources/prepare-update.sh"
expect_reject() {
  local label="$1"; shift
  if bash "$script" "$@" >/dev/null 2>&1; then
    echo "ERROR: el actualizador aceptó entrada inválida: $label"
    exit 1
  fi
  [[ ! -e "$root/stage/release.zip" ]] || {
    echo "ERROR: se inició una descarga antes de validar: $label"
    exit 1
  }
}
url="https://github.com/programmerbaez/Lynko/releases/download/v1.6.1/Lynko-1.6.1-macOS-x86_64.zip"
digest="$(printf '%064d' 0)"
expect_reject "versión" "$url" "1.6" "$digest" 1024 x86_64 "$root/stage"
expect_reject "digest" "$url" "1.6.1" "not-a-sha256" 1024 x86_64 "$root/stage"
expect_reject "tamaño" "$url" "1.6.1" "$digest" "1024x" x86_64 "$root/stage"
expect_reject "arquitectura" "$url" "1.6.1" "$digest" 1024 i386 "$root/stage"
expect_reject "origen externo" "https://example.org/Lynko.zip" "1.6.1" "$digest" 1024 x86_64 "$root/stage"
expect_reject "nombre de artefacto" "https://github.com/programmerbaez/Lynko/releases/download/v1.6.1/other.zip" "1.6.1" "$digest" 1024 x86_64 "$root/stage"
expect_reject "directorio inexistente" "$url" "1.6.1" "$digest" 1024 x86_64 "$root/missing"
echo "OK: el preparador rechaza versión, hash, tamaño, arquitectura, origen, artefacto y staging inválidos antes de descargar"
