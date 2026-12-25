#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export HOME="$root/Test Home"
base="$HOME/Library/Application Support/Lynko/Runtimes"
mkdir -p "$base/catalog" "$base/node/22.1.0/bin"
printf '#!/bin/bash\necho v22.1.0\n' > "$base/node/22.1.0/bin/node"
chmod +x "$base/node/22.1.0/bin/node"
cat >"$base/catalog/node.json" <<'JSON'
[{"version":"v22.1.0","npm":"10","files":["osx-x64-tar"]},{"version":"v24.0.0","npm":"11","files":["osx-x64-tar","osx-arm64-tar"]},{"version":"v22.10.0","npm":"10","files":["osx-x64-tar"]},{"version":"v22.2.0","npm":"10","files":["osx-x64-tar"]},{"version":"v27.0.0-alpha","files":[]}]
JSON
perl Resources/catalog.pl node local x64 12.7.6 "" > "$root/monterey"
perl Resources/catalog.pl node local arm64 14.0.0 "" > "$root/arm"
perl -MJSON::PP -e '
sub load { open my $f,"<",shift or die; local $/; return decode_json(<$f>)->{rows}; }
my $m=load($ARGV[0]); my $a=load($ARGV[1]);
die unless @$m==2 && $m->[0]{items}[0]{method} eq "";
die unless $m->[1]{items}[0]{version} eq "22.10.0" && $m->[1]{items}[2]{path} =~ /bin.node$/;
die unless $a->[0]{items}[0]{method} eq "node" && $a->[1]{items}[0]{method} eq "";
print "OK: versiones, arquitectura, Monterey, instalación privada y rutas con espacios\n";
' "$root/monterey" "$root/arm"

mkdir -p "$base/php/8.3.12/bin" "$root/hung"
printf '#!/bin/bash\nexec sleep 45\n' > "$root/hung/php"
printf '#!/bin/bash\n[[ "$1" == "-n" ]] || exit 1\necho "PHP 8.3.12 (cli)"\n' > "$base/php/8.3.12/bin/php"
chmod +x "$root/hung/php" "$base/php/8.3.12/bin/php"
printf '{"8.4.1":{"source":[{"filename":"php-8.4.1.tar.gz","sha256":"%064d"}]}}' 1 > "$base/catalog/php8.json"
SECONDS=0
perl Resources/catalog.pl php preview x64 12.7.6 "$root/hung/php" > "$root/php"
(( SECONDS < 7 ))
perl -MJSON::PP -0777 -e '
my $c=decode_json(<>);
die unless $c->{warning}=~/Tiempo agotado/;
my %by=map { $_->{branch}=>$_->{items}[0] } @{$c->{rows}};
die unless $by{"8.3"}{path}=~/8\.3\.12\/bin\/php$/ && $by{"8.4"}{method} eq "source";
print "OK: PHP bloqueado, caché y detección sin php.ini\n";
' "$root/php"
# Simulate a network failure without external connections.
sed 's|/usr/bin/curl|/usr/bin/false|g' Resources/catalog.pl > "$root/offline.pl"
perl "$root/offline.pl" php online x64 12.7.6 "" > "$root/offline"
perl -MJSON::PP -0777 -e '
my $c=decode_json(<>);
die unless $c->{warning} && grep { $_->{branch} eq "8.4" } @{$c->{rows}};
print "OK: caché disponible sin conexión\n";
' "$root/offline"
