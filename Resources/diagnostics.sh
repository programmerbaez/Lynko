#!/bin/bash
export PATH=/opt/local/bin:/opt/local/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
sw_vers
uname -m
for x in /opt/local/bin/php[0-9]* "$HOME"/Library/Application\ Support/Lynko/Runtimes/php/*/bin/php "$HOME"/Library/Application\ Support/Lynko/Runtimes/node/*/bin/node php node npm caddy cloudflared redis-server /opt/local/lib/mysql8/bin/mysqld /opt/local/lib/postgresql16/bin/postgres; do
 if command -v "$x" >/dev/null; then echo "$x"; "$x" --version 2>&1 | head -2; else echo "Sin detectar: $x"; fi
done
echo "PHP seleccionado"
"$1" -v
"$1" -m
