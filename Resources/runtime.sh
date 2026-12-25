#!/bin/bash
set -euo pipefail
umask 077
export PATH=/opt/local/bin:/opt/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin
kind=$1
v=$2
arch=$3
[[ "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 64
[[ "$kind" == php || "$kind" == node ]] || exit 64
[[ "$arch" == arm64 || "$arch" == x64 ]] || exit 64
base="$HOME/Library/Application Support/Lynko/Runtimes"
dest="$base/$kind/$v"
mkdir -p "$base/$kind"
[[ ! -e "$dest" ]] || { echo "La carpeta ya existe. Revisa la instalación."; exit 1; }
work=$(mktemp -d /private/tmp/lynko.XXXXXXXX)
stage=$(mktemp -d "$base/$kind/.lynko.XXXXXXXX")
trap 'rm -rf "$work" "$stage"' EXIT
cd "$work"
fetch() {
  /usr/bin/curl -q --proto '=https' --proto-redir '=https' -fSL --retry 2 --connect-timeout 15 --max-time 1200 "$1" -o "$2"
}
verify() {
  [[ "$1" =~ ^[a-fA-F0-9]{64}$ ]] || { echo 'No hay SHA-256 válido'; exit 1; }
  printf '%s  archive.tar.gz\n' "$1" | /usr/bin/shasum -a 256 -c -
}
if [[ "$kind" == node ]]; then
  major=${v%%.*}
  minimum=$(/usr/bin/sw_vers -productVersion | awk -F. '{print 100*$1+$2}')
  if ((major >= 24 && major <= 26 && minimum < 1305)); then echo 'Requiere macOS 13.5'; exit 1; fi
  file="node-v$v-darwin-$arch.tar.gz"
  url="https://nodejs.org/dist/v$v"
  fetch "$url/SHASUMS256.txt" hashes
  sum=$(awk -v f="$file" '$2 == f {print $1;exit}' hashes)
  [[ -n "$sum" ]] || { echo 'Sin descarga verificable para esta arquitectura'; exit 1; }
  fetch "$url/$file" archive.tar.gz
  verify "$sum"
  /usr/bin/tar -xzf archive.tar.gz -C "$stage" --strip-components 1
  [[ "$("$stage/bin/node" --version)" == "v$v" ]]
  PATH="$stage/bin:$PATH" "$stage/bin/npm" --version
else
  major=${v%%.*}
  [[ $major -ge 7 ]] || exit 64
  /opt/local/bin/pkg-config --exists libxml-2.0 openssl sqlite3 oniguruma libcurl libzip || { echo 'Instala las dependencias PHP desde Lynko'; exit 1; }
  file="php-$v.tar.gz"
  sum=$(/usr/bin/perl -MJSON::PP -0777 -e 'my ($v,$file,$path)=@ARGV; open my $fh,"<",$path or die $!; my $r=decode_json(<$fh>); for(@{$r->{$v}{source}}){if($_->{filename} eq $file){print $_->{sha256};last}}' "$v" "$file" "$base/catalog/php$major.json")
  [[ -n "$sum" ]] || exit 65
  fetch "https://www.php.net/distributions/$file" archive.tar.gz || fetch "https://museum.php.net/php$major/$file" archive.tar.gz
  verify "$sum"
  /usr/bin/tar -xzf archive.tar.gz
  cd "php-$v"
  # Compatibilidad con libxml2 reciente (MacPorts instala 2.14 o superior).
  # libxml2 2.14 ya no define ATTRIBUTE_UNUSED y PHP sin el arreglo oficial
  # (anterior a 8.1.27, 8.2.14 y 8.3.1) falla en ext/libxml. Se sustituye por el
  # atributo del compilador, que es exactamente lo que expandía la macro.
  unused=$(/usr/bin/grep -rlw 'ATTRIBUTE_UNUSED' ext 2>/dev/null || true)
  [[ -z "$unused" ]] || /usr/bin/perl -pi -e 's/\bATTRIBUTE_UNUSED\b/__attribute__((unused))/g' $unused
  export CPPFLAGS="-I/opt/local/include" LDFLAGS="-L/opt/local/lib"
  export PKG_CONFIG_PATH="/opt/local/lib/pkgconfig:/opt/local/share/pkgconfig"
  options=(--enable-cli --disable-cgi --disable-phpdbg --disable-fpm --without-pear --enable-mbstring --enable-bcmath --with-openssl --with-curl --with-zlib --with-iconv=/opt/local --with-pdo-mysql=mysqlnd --with-mysqli=mysqlnd --with-pdo-sqlite --with-sqlite3)
  if [[ "$major" == 7 && "$v" != 7.4.* ]]; then options+=(--enable-zip); else options+=(--with-zip); fi
  # PHP 7.0 solo localiza libxml2 mediante xml2-config y zlib dentro de directorios indicados.
  if [[ "$v" == 7.0.* && -x /opt/local/bin/xml2-config ]]; then options+=(--with-libxml-dir=/opt/local --with-zlib=/opt/local); fi
  ./configure "${options[@]}"
  /usr/bin/make -j2 sapi/cli/php
  mkdir -p "$stage/bin"
  /usr/bin/install -m 755 sapi/cli/php "$stage/bin/php"
  [[ "$("$stage/bin/php" -n -r 'echo PHP_VERSION;')" == "$v" ]]
  "$stage/bin/php" -r 'foreach(["openssl","mbstring","pdo_sqlite","curl","zip"] as $m) if(!extension_loaded($m)){echo "Falta $m\n";exit(1);}'
fi
[[ ! -e "$dest" ]]
mv "$stage" "$dest"
echo "Versión verificada en $dest. Selecciona Usar para activarla."
