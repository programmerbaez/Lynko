#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin="${LYNKO_CLI:-target/release/lynko}"
[[ -x "$bin" ]] || { echo "CLI no compilada: $bin"; exit 1; }
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home"
mkdir -p "$HOME"
expected_version="$(tr -d '[:space:]' < VERSION)"
"$bin" --version | grep -Fx "lynko $expected_version"
"$bin" help | grep -q 'doctor'
"$bin" doctor --json | grep -q '"architecture"'
"$bin" status --json | grep -q '"database_exists":false'
"$bin" sites list --json | grep -Fx '{"sites":[]}'
"$bin" services list --json | grep -Fx '{"services":[]}'
db_dir="$HOME/Library/Application Support/Lynko"
mkdir -p "$db_dir"
sqlite3 "$db_dir/lynko.sqlite" <<'SQL'
CREATE TABLE projects (id TEXT, root TEXT, name TEXT, port INTEGER, php TEXT, created_at TEXT, updated_at TEXT);
CREATE TABLE services (id TEXT, kind TEXT, configuration TEXT, updated_at TEXT);
INSERT INTO projects VALUES ('p1', '/tmp/Proyecto con espacios', 'Demo con espacios', 8123, 'php', '', '');
INSERT INTO services VALUES ('s1', 'mysql', '{}', '');
SQL
"$bin" status --json | grep -q '"database_exists":true'
"$bin" sites list --json | grep -Fq 'Demo con espacios'
"$bin" sites list --json | grep -Fq '/tmp/Proyecto con espacios'
"$bin" services list --json | grep -q 'mysql'
if "$bin" unknown >/dev/null 2>&1; then echo "ERROR: CLI aceptó un comando inválido"; exit 1; fi
if "$bin" sites start "Proyecto con espacios" >/dev/null 2>&1; then echo "ERROR: CLI aceptó start no implementado"; exit 1; fi
echo "OK: versión, ayuda, doctor, status, consultas JSON y argumentos inválidos de CLI"
