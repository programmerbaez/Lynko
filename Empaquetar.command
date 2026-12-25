#!/bin/bash
set -Eeuo pipefail
cd "$(dirname "$0")"
LYNKO_PACKAGE=1 bash Compilar.command
version="$(tr -d '[:space:]' < VERSION)"
arch="$(uname -m)"
minimum=$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' Info.plist)
identifier=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$identifier" == dev.baez.Lynko ]] || exit 64
cd dist
name="Lynko-$version-macOS-$arch.zip"
work="$(mktemp -d "$PWD/.package.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
codesign --verify --deep --strict Lynko.app
lipo Lynko.app/Contents/MacOS/Lynko -verify_arch "$arch"
lipo Lynko.app/Contents/Resources/cli/lynko -verify_arch "$arch"
[[ -x Lynko.app/Contents/MacOS/Lynko && -x Lynko.app/Contents/Resources/cli/lynko ]] || { echo "ERROR: faltan los ejecutables GUI o CLI."; exit 1; }
if cmp -s Lynko.app/Contents/MacOS/Lynko Lynko.app/Contents/Resources/cli/lynko; then echo "ERROR: GUI y CLI no son ejecutables independientes."; exit 1; fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' Lynko.app/Contents/Info.plist)" == Lynko ]] || { echo "ERROR: CFBundleExecutable no identifica la GUI."; exit 1; }
[[ "$("Lynko.app/Contents/Resources/cli/lynko" --version)" == "lynko $version" ]] || { echo "ERROR: la CLI empaquetada no responde con la versión esperada."; exit 1; }
/usr/bin/zip -qry "$work/$name" Lynko.app
unzip -tq "$work/$name"
mv "$work/$name" "$name"
digest="$(shasum -a 256 "$name" | awk '{print $1}')"
printf '%s  %s\n' "$digest" "$name" > "$name.sha256"
printf '{\n  "schema": 1,\n  "name": "Lynko",\n  "version": "%s",\n  "bundle_identifier": "%s",\n  "architecture": "%s",\n  "minimum_macos": "%s",\n  "signature": "ad-hoc",\n  "artifact": "%s",\n  "sha256": "%s"\n}\n' "$version" "$identifier" "$arch" "$minimum" "$name" "$digest" > "Lynko-$version-macOS-$arch.manifest.json"
shasum -a 256 -c "$name.sha256"
echo "Paquete verificado: dist/$name"
echo "Manifiesto: dist/Lynko-$version-macOS-$arch.manifest.json"
echo "Etiqueta sugerida: v$version"
echo "No se ha publicado ningún archivo."
