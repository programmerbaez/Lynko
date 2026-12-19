#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
pid=$1
old=$2
new=$3
digest=$4
[[ "$pid" =~ ^[0-9]+$ && "$old" == /*/Lynko.app && -d "$old" && ! -L "$old" && -d "$new" ]] || exit 64
parent=$(dirname "$old")
for ((i=0;i<120;i++)); do
  if ! kill -0 "$pid" 2>/dev/null; then break; fi
  sleep 0.25
done
if kill -0 "$pid" 2>/dev/null; then echo 'Lynko no se cerró'; exit 1; fi
work=$(mktemp -d "$parent/.Lynko-update.XXXXXXXX")
backup="$parent/Lynko-anterior-$(date +%Y%m%d-%H%M%S).app"
[[ ! -e "$backup" ]] || exit 1
restore() {
  if [[ -d "$backup" ]]; then
    if [[ -d "$old" ]]; then mv "$old" "$work/rechazada.app"; fi
    mv "$backup" "$old"
  fi
  open "$old" || true
  /usr/bin/osascript -e 'display alert "Lynko" message "No se pudo completar la actualización. Revisa Actualizacion.log en los datos de Lynko."' || true
}
trap restore ERR
archive="$(dirname "$(dirname "$new")")/release.zip"
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
ditto -x -k "$archive" "$work"
codesign --verify --deep --strict "$work/Lynko.app"
mv "$old" "$backup"
mv "$work/Lynko.app" "$old"
open "$old"
trap - ERR
rmdir "$work" || true
echo "Respaldo: $backup"
