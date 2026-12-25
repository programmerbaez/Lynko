#!/bin/bash
# Lynko P05 database backup helper. Runs as the current user; never logs secrets.
set -euo pipefail
umask 077
export PATH=/opt/local/bin:/opt/local/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
base="${LYNKO_DATA_DIR:-$HOME/Library/Application Support/Lynko}"
action="${1:-}"
engine="${2:-}"
database="${3:-}"
project="${4:-}"
[[ "$action" == "backup" ]] || { echo "Acción no admitida."; exit 64; }
[[ "$engine" == "mysql" || "$engine" == "postgres" ]] || { echo "Motor no admitido para respaldo SQL."; exit 64; }
[[ "$database" =~ ^[A-Za-z0-9_]+$ ]] || { echo "Nombre de base de datos inválido."; exit 65; }
[[ "$project" =~ ^[A-Za-z0-9-]+$ ]] || { echo "Identificador de proyecto inválido."; exit 65; }
service="$base/$engine"
envfile="$service/laravel.env"
[[ -f "$envfile" && -f "$service/password" ]] || { echo "Inicia el servicio y verifica sus credenciales locales."; exit 66; }
value() { /usr/bin/sed -n "s/^$1=//p" "$envfile" | /usr/bin/head -n 1 | /usr/bin/tr -d '\r'; }
user="$(value DB_USERNAME)"
password="$(value DB_PASSWORD)"
[[ "$user" =~ ^[A-Za-z0-9_]+$ && "$password" =~ ^[0-9a-f]{48}$ ]] || { echo "Credenciales locales no válidas; no se imprimieron."; exit 65; }
out="$base/DatabaseBackups"
mkdir -p "$out"
chmod 700 "$out"
stamp="$(/bin/date +%Y%m%d-%H%M%S)"
name="lynko-$engine-$project-$stamp"
tmp="$out/.$name.partial"
target="$out/$name.$([[ "$engine" == "mysql" ]] && echo sql || echo dump)"
secret_file="$out/.$name.credentials"
cleanup() { /bin/rm -f "$secret_file" "$tmp"; }
trap cleanup EXIT INT TERM
if [[ "$engine" == "mysql" ]]; then
  bin="${LYNKO_MYSQL_BIN:-/opt/local/lib/mysql8/bin}"
  [[ -x "$bin/mysqldump" ]] || { echo "No se encontró mysqldump de MySQL 8."; exit 69; }
  printf '[client]\nuser=%s\npassword=%s\nhost=127.0.0.1\nport=13306\nprotocol=tcp\n' "$user" "$password" > "$secret_file"
  chmod 600 "$secret_file"
  "$bin/mysqldump" --defaults-extra-file="$secret_file" --single-transaction --quick --skip-lock-tables --no-tablespaces "$database" > "$tmp"
else
  bin="${LYNKO_POSTGRES_BIN:-/opt/local/lib/postgresql16/bin}"
  [[ -x "$bin/pg_dump" ]] || { echo "No se encontró pg_dump de PostgreSQL 16."; exit 69; }
  printf '127.0.0.1:15432:%s:%s:%s\n' "$database" "$user" "$password" > "$secret_file"
  chmod 600 "$secret_file"
  PGPASSFILE="$secret_file" "$bin/pg_dump" --host=127.0.0.1 --port=15432 --username="$user" --format=custom --no-owner --no-acl --file="$tmp" "$database"
fi
[[ -s "$tmp" ]] || { echo "El motor generó un archivo vacío."; exit 70; }
mv "$tmp" "$target"
size="$(/usr/bin/stat -f %z "$target")"
sum="$(/usr/bin/shasum -a 256 "$target" | /usr/bin/awk '{print $1}')"
id="$(/usr/bin/uuidgen | /usr/bin/tr '[:upper:]' '[:lower:]')"
created="$(/bin/date +%s)"
meta="$target.json"
printf '{"id":"%s","filename":"%s","engine":"%s","project":"%s","createdAt":%s,"byteCount":%s,"checksum":"%s"}\n' "$id" "$(basename "$target")" "$engine" "$project" "$created" "$size" "$sum" > "$meta"
chmod 600 "$target" "$meta"
echo "Respaldo creado y registrado: $(basename "$target") · $size bytes · SHA-256 $sum"
