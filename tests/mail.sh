#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
perl -pe 's/\r?\n/\r\n/' tests/sample.eml > "$tmp/letter 1.eml"
file="$tmp/letter 1.eml"
perl Resources/mail.pl index "$file" > "$tmp/index"
perl Resources/mail.pl detail "$file" > "$tmp/body"
perl Resources/mail.pl attachment "$file" 0 > "$tmp/bytes"
printf 'Hola' | cmp - "$tmp/bytes"
perl -MJSON::PP -Mutf8 -e '
sub readJson { open my $f,"<",shift or die; local $/; return decode_json(<$f>); }
my $h=readJson($ARGV[0])->[0]; my $b=readJson($ARGV[1]);
die unless $h->{subject} eq "Prueba de código" && $h->{sender} eq "demo\@example.test";
die unless $b->{text} eq "Faro funciona ñ" && $b->{html} eq "<b>Hola</b>";
die unless $b->{files}[0] eq "archivo.txt";
print "OK: MIME, CRLF, quoted-printable, HTML, Base64, adjunto\n";
' "$tmp/index" "$tmp/body"
