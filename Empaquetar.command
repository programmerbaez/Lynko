#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
LYNKO_PACKAGE=1 bash Compilar.command
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
arch=$(uname -m)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 64
cd dist
name="Lynko-$version-macOS-$arch.zip"
work=$(mktemp -d "$PWD/.package.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
codesign --verify --deep --strict Lynko.app
lipo Lynko.app/Contents/MacOS/Lynko -verify_arch "$arch"
/usr/bin/zip -qry "$work/$name" Lynko.app
unzip -tq "$work/$name"
mv "$work/$name" "$name"
shasum -a 256 "$name" > "$name.sha256"
echo "Paquete preparado en dist/$name"
echo "Etiqueta de GitHub Releases: v$version"
echo "No se ha publicado ningún archivo."
