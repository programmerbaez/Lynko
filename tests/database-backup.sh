#!/bin/bash
set -euo pipefail
root="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$root"' EXIT
export HOME="$root/home"
export LYNKO_DATA_DIR="$root/data"
export LYNKO_MYSQL_BIN="$root/mysql-bin"
export LYNKO_POSTGRES_BIN="$root/postgres-bin"
mkdir -p "$HOME" "$LYNKO_DATA_DIR/mysql" "$LYNKO_DATA_DIR/postgres" "$LYNKO_MYSQL_BIN" "$LYNKO_POSTGRES_BIN"
secret=0123456789abcdef0123456789abcdef0123456789abcdef
for engine in mysql postgres; do
  printf 'DB_USERNAME=lynko\nDB_PASSWORD=%s\n' "$secret" > "$LYNKO_DATA_DIR/$engine/laravel.env"
  printf '%s\n' "$secret" > "$LYNKO_DATA_DIR/$engine/password"
done
cat > "$LYNKO_MYSQL_BIN/mysqldump" <<'SH'
#!/bin/bash
set -euo pipefail
config="${1#--defaults-extra-file=}"
[[ -f "$config" ]]
[[ "$(/usr/bin/stat -f %Lp "$config")" == 600 ]]
grep -q '^user=lynko$' "$config"
grep -q '^password=0123456789abcdef0123456789abcdef0123456789abcdef$' "$config"
echo '-- MySQL logical dump'
echo 'CREATE TABLE p05_test (id INTEGER);'
SH
cat > "$LYNKO_POSTGRES_BIN/pg_dump" <<'SH'
#!/bin/bash
set -euo pipefail
[[ -n "${PGPASSFILE:-}" && -f "$PGPASSFILE" ]]
[[ "$(/usr/bin/stat -f %Lp "$PGPASSFILE")" == 600 ]]
grep -q 'lynko:0123456789abcdef0123456789abcdef0123456789abcdef' "$PGPASSFILE"
for arg in "$@"; do
  case "$arg" in --file=*) printf 'PGDMP-test-data' > "${arg#--file=}" ;; esac
done
SH
chmod +x "$LYNKO_MYSQL_BIN/mysqldump" "$LYNKO_POSTGRES_BIN/pg_dump"
script="$(cd "$(dirname "$0")/.." && pwd)/Resources/database.sh"
bash "$script" backup mysql lynko project-123 > "$root/mysql.out"
bash "$script" backup postgres postgres project-123 > "$root/postgres.out"
mysql_file="$(/usr/bin/find "$LYNKO_DATA_DIR/DatabaseBackups" -name '*.sql' -type f | /usr/bin/head -n 1)"
pg_file="$(/usr/bin/find "$LYNKO_DATA_DIR/DatabaseBackups" -name '*.dump' -type f | /usr/bin/head -n 1)"
[[ -s "$mysql_file" && -s "$pg_file" ]]
[[ "$(/usr/bin/stat -f %Lp "$mysql_file")" == 600 ]]
[[ "$(/usr/bin/stat -f %Lp "$pg_file")" == 600 ]]
[[ -s "$mysql_file.json" && -s "$pg_file.json" ]]
! grep -q "$secret" "$mysql_file" "$pg_file" "$mysql_file.json" "$pg_file.json"
if bash "$script" backup mysql 'bad;drop' project-123 >/dev/null 2>&1; then
  echo "ERROR: accepted an unsafe database identifier"; exit 1
fi
echo "OK: MySQL/PostgreSQL backups, 0600 credentials, metadata, invalid-name rejection"
