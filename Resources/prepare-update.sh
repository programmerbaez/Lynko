#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
url=$1
version=$2
digest=$3
size=$4
arch=$5
stage=$6
[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && $digest =~ ^[0-9a-f]{64}$ && $size =~ ^[0-9]+$ ]] || exit 64
[[ $arch == x86_64 || $arch == arm64 ]] || exit 64
valid=no
for prefix in v ''; do
  for target in "$arch" universal; do
    for repo in Faro Lynko; do
      if [[ "$url" == "https://github.com/programmerbaez/$repo/releases/download/$prefix$version/Lynko-$version-macOS-$target.zip" ]]; then valid=yes; fi
    done
  done
done
[[ "$valid" == yes && "$stage" == /* && -d "$stage" ]] || exit 64
cd "$stage"
curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 300 --max-filesize 268435456 -o release.zip "$url"
[[ $(stat -f %z release.zip) == "$size" ]] || { echo 'Descarga incompleta'; exit 1; }
printf '%s  release.zip\n' "$digest" | shasum -a 256 -c - >/dev/null || { echo 'El SHA-256 no coincide'; exit 1; }
unzip -Z1 release.zip | awk '/(^|\/)\.\.(\/|$)|^\/|\\/ {exit 1} !/^Lynko\.app\// {exit 1}' || { echo 'Estructura ZIP inesperada'; exit 1; }
ditto -x -k release.zip unpacked
app=unpacked/Lynko.app
[[ -d "$app" && -z "$(find "$app" -type l -print)" ]] || { echo 'Paquete con enlaces no admitidos'; exit 1; }
info="$app/Contents/Info.plist"
read_key() { /usr/libexec/PlistBuddy -c "Print :$1" "$info"; }
[[ $(read_key CFBundleIdentifier) == dev.baez.Faro && $(read_key CFBundleExecutable) == Lynko && $(read_key CFBundleShortVersionString) == "$version" ]] || { echo 'Identidad o versión incorrecta'; exit 1; }
minimum=$(read_key LSMinimumSystemVersion)
perl -e 'my @os=split /\./,$ARGV[0]; my @min=split /\./,$ARGV[1]; for(0..2){exit 1 if ($os[$_]//0)<($min[$_]//0);exit 0 if ($os[$_]//0)>($min[$_]//0)}' "$(sw_vers -productVersion)" "$minimum" || { echo "Requiere macOS $minimum"; exit 1; }
lipo "$app/Contents/MacOS/Lynko" -verify_arch "$arch" || { echo 'Arquitectura incompatible'; exit 1; }
codesign --verify --strict --deep "$app"
