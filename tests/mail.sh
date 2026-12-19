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
mkdir "$tmp/IE" "$tmp/SGI Billar"
printf 'APP_NAME="Sistema Académico IE"\nMAIL_FROM_NAME="\044{APP_NAME}"\nMAIL_FROM_ADDRESS=shared@example.test\n' > "$tmp/IE/.env"
printf 'MAIL_FROM_NAME=SGI\nMAIL_FROM_ADDRESS=shared@example.test\n' > "$tmp/SGI Billar/.env"
export FARO_MAIL_SITES="$tmp/sites.json"
printf '[{"root":"%s/IE"},{"root":"%s/SGI Billar"}]' "$tmp" "$tmp" > "$FARO_MAIL_SITES"
tag=$(printf '%s' "$tmp/SGI Billar" | shasum -a 256 | cut -c1-16)
printf 'From: Sistema Académico IE <shared@example.test>\n\nTest' > "$tmp/old.eml"
printf 'From: shared@example.test\n\nTest' > "$tmp/shared.eml"
cp "$tmp/old.eml" "$tmp/1--faro-$tag.test.eml"
perl Resources/mail.pl index "$tmp/old.eml" "$tmp/shared.eml" "$tmp/1--faro-$tag.test.eml" | perl -MJSON::PP -e '
my $m=decode_json(<STDIN>);
die unless $m->[0]{project} =~ m{/IE$} && !defined $m->[1]{project} && $m->[2]{project} =~ m{/SGI Billar$};
print "OK: histórico IE, remitente ambiguo, identificador de SGI Billar\n";'
