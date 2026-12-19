#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT
export HOME="$root/Test Home"
base="$HOME/Library/Application Support/Faro/Runtimes"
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
