#!/bin/bash
# Run as the logged-in user, never via sudo.
set -euo pipefail
umask 077
export PATH=/opt/local/bin:/opt/local/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
base="$HOME/Library/Application Support/Lynko"
case "${1:-}" in mysql|postgres|redis) ;; *) exit 64;; esac
mkdir -p "$base/$1"
cd "$base/$1"
rm -f service.pid
secret() {
  if [[ ! -s "$1" ]]; then
    [[ ! -e data ]] || { echo "Falta $1. Restaura tu copia de seguridad."; exit 1; }
    openssl rand -hex 24 > "$1"
  fi
}
secret password
pw=$(cat password)
[[ "$pw" =~ ^[0-9a-f]{48}$ ]] || exit 65
# Fresh clusters use the Lynko SQL identity. Existing clusters retain their
# actual identity and generated .env credentials; changing it would break apps.
if [[ "$1" == mysql || "$1" == postgres ]]; then
  if [[ -f account-name ]]; then
    account=$(cat account-name)
  elif [[ -e data ]]; then
    account=faro
  else
    account=lynko
  fi
  [[ "$account" == faro || "$account" == lynko ]] || exit 65
  if [[ ! -f account-name ]]; then
    printf '%s\n' "$account" > account-name
  fi
fi
case "$1" in
mysql)
  bin=/opt/local/lib/mysql8/bin
  [[ -x "$bin/mysqld" ]] || { echo "Instala mysql8 con MacPorts"; exit 1; }
  secret admin
  admin=$(cat admin)
  [[ "$admin" =~ ^[0-9a-f]{48}$ ]] || exit 65
  opts=(--no-defaults --basedir=/opt/local/lib/mysql8 --datadir="$PWD/data" --socket="$PWD/mysql.sock" --mysqlx=OFF --pid-file="$PWD/mysql.pid")
  if [[ ! -e data ]]; then
    "$bin/mysqld" "${opts[@]}" --initialize-insecure
    touch pending
  fi
  if [[ -f pending ]]; then
    cat > init.sql <<SQL
ALTER USER 'root'@'localhost' IDENTIFIED BY '$admin';
CREATE DATABASE IF NOT EXISTS $account;
CREATE USER IF NOT EXISTS '$account'@'127.0.0.1' IDENTIFIED BY '$pw';
GRANT ALL ON $account.* TO '$account'@'127.0.0.1';
SQL
    "$bin/mysqld" "${opts[@]}" --skip-networking --init-file="$PWD/init.sql" --daemonize
    printf '[client]\nuser=root\npassword=%s\n' "$admin" > client.cnf
    "$bin/mysqladmin" --defaults-file="$PWD/client.cnf" --socket="$PWD/mysql.sock" shutdown
    rm -f init.sql client.cnf pending
    touch ready
  fi
  [[ -f ready ]] || { echo "Inicialización incompleta. No se abrirá el puerto."; exit 1; }
  printf 'DB_CONNECTION=mysql\nDB_HOST=127.0.0.1\nDB_PORT=13306\nDB_DATABASE=%s\nDB_USERNAME=%s\nDB_PASSWORD=%s\n' "$account" "$account" "$pw" > laravel.env
  printf "%s" "$$" > service.pid
  exec "$bin/mysqld" "${opts[@]}" --bind-address=127.0.0.1 --port=13306 --skip-name-resolve
  ;;
postgres)
  bin=/opt/local/lib/postgresql16/bin
  [[ -x "$bin/postgres" ]] || { echo "Instala postgresql16 con MacPorts"; exit 1; }
  if [[ ! -e data ]]; then
    "$bin/initdb" -D data -U "$account" --pwfile=password --auth=scram-sha-256 --encoding=UTF8 --locale=C
  fi
  printf 'DB_CONNECTION=pgsql\nDB_HOST=127.0.0.1\nDB_PORT=15432\nDB_DATABASE=postgres\nDB_USERNAME=%s\nDB_PASSWORD=%s\n' "$account" "$pw" > laravel.env
  printf "%s" "$$" > service.pid
  exec "$bin/postgres" -D data -h 127.0.0.1 -p 15432 -c unix_socket_directories=
  ;;
redis)
  printf 'bind 127.0.0.1\nport 16379\nprotected-mode yes\nrequirepass %s\nappendonly yes\ndaemonize no\n' "$pw" > redis.conf
  printf 'REDIS_HOST=127.0.0.1\nREDIS_PORT=16379\nREDIS_PASSWORD=%s\n' "$pw" > laravel.env
  printf "%s" "$$" > service.pid
  exec redis-server "$PWD/redis.conf"
  ;;
esac
