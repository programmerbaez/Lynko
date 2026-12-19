#!/bin/bash
# Exercise the real swap logic in an isolated directory with mock macOS commands.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
mkdir -p "$root/bin" "$root/stage/unpacked/Lynko.app"
sed -e 's|^export PATH=.*|export PATH="$MOCK_BIN:/usr/bin:/bin"|' \
    -e 's|/usr/bin/osascript|true|' Resources/apply-update.sh > "$root/helper"
export MOCK_BIN="$root/bin"
printf '#!/bin/bash\nmkdir -p "$4/Lynko.app"\necho new > "$4/Lynko.app/version"\n' > "$root/bin/ditto"
printf '#!/bin/bash\nexit 0\n' > "$root/bin/codesign"
printf '#!/bin/bash\n[[ "$(cat "$1/version")" != "$FAIL" ]]\n' > "$root/bin/open"
chmod +x "$root/bin/"*
echo archive > "$root/stage/release.zip"
digest=$(shasum -a 256 "$root/stage/release.zip" | cut -d' ' -f1)
for mode in success rollback; do
    app="$root/$mode/Lynko.app"
    mkdir -p "$app"
    echo old > "$app/version"
    export FAIL=none
    if [[ "$mode" == rollback ]]; then export FAIL=new; fi
    sleep 1 &
    pid=$!
    bash "$root/helper" "$pid" "$app" "$root/stage/unpacked/Lynko.app" "$digest" &
    helper=$!
    sleep 0.1
    [[ $(cat "$app/version") == old ]]
    wait "$pid"
    if [[ "$mode" == success ]]; then
        wait "$helper"
        [[ $(cat "$app/version") == new && $(cat "$root/$mode"/Lynko-anterior-*/version) == old ]]
    else
        if wait "$helper"; then exit 1; fi
        [[ $(cat "$app/version") == old ]]
    fi
done
echo "OK: espera, respaldo, sustitución y restauración simulada"
