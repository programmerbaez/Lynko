#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source_file="DoctorMonitor.swift"
grep -q '262144' "$source_file"
grep -q 'withTemplate: "\$1\$2\[REDACTED\]"' "$source_file"
grep -q 'No se ejecutan migraciones' "$source_file"
grep -q 'Ruta local configurada (omitida por privacidad)' "$source_file"
grep -q 'private func hostArchitecture() -> String' "$source_file"
if grep -Eiq 'migrate:fresh|db:wipe|artisan migrate|composer update|npm install' "$source_file"; then
  echo "ERROR: se detectó un comando de mutación automática en DoctorMonitor.swift"
  exit 1
fi
echo "OK: límites de registros, redacción, privacidad y ausencia de comandos destructivos"
