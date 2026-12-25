#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin="${LYNKO_CLI:-target/release/lynko}"
[[ -x "$bin" ]] || { echo "CLI no compilada: $bin"; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME"
"$bin" --version | grep -Fx "lynko 1.6.0"
"$bin" help | grep -q 'doctor'
"$bin" doctor --json | grep -q '"architecture"'
"$bin" status --json | grep -q '"database_exists":false'
"$bin" sites list --json | grep -Fx '{"sites":[]}'
"$bin" services list --json | grep -Fx '{"services":[]}'
if "$bin" unknown >/dev/null 2>&1; then echo "ERROR: CLI aceptó un comando inválido"; exit 1; fi
if "$bin" sites start "Proyecto con espacios" >/dev/null 2>&1; then echo "ERROR: CLI aceptó start no implementado"; exit 1; fi
echo "OK: versión, ayuda, doctor, status, consultas JSON y argumentos inválidos de CLI"
