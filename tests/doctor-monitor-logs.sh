#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")/.."

doctor="DoctorMonitor.swift"
panels="Panels.swift"

# Registros must start with no source selected and must not enumerate/read all
# project logs as a batch when the Doctor & Monitor panel appears.
grep -Fq '@State private var logSource = ""' "$doctor"
grep -Fq 'private var selectedLogSource: LynkoLogSource?' "$doctor"
grep -Fq 'guard let source = selectedLogSource else' "$doctor"
grep -Fq 'FileHandle(forReadingFrom: url)' "$doctor"
grep -Fq 'read(upToCount: 262144)' "$doctor"
grep -Fq 'DispatchQueue.global(qos: .utility).async(execute: work)' "$doctor"
grep -Fq 'logReadWorkItem?.cancel()' "$doctor"
grep -Fq 'guard section == "Registros" else { return }' "$doctor"
! grep -Fq 'logSource == "Todos"' "$doctor"
! grep -Fq 'let selected = logs.filter' "$doctor"
! grep -Fq 'private var logs: [(String, URL)]' "$doctor"

# Integrations should remain a compact per-project action list.
grep -Fq 'Label("Diagnóstico",systemImage:"stethoscope")' "$panels"
grep -Fq 'Menu {' "$panels"
grep -Fq 'Limpiar configuración Laravel de ' "$panels"

echo "OK: registros bajo demanda, origen único, lectura acotada/cancelable e Integraciones compactas"
