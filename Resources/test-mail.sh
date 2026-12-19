#!/bin/bash
set -eu
printf 'From: Lynko <demo@example.test>\r\nTo: local@example.test\r\nSubject: Prueba desde Lynko\r\n\r\nLa captura de correo funciona.\r\n' | /usr/bin/curl --silent --show-error --max-time 10 --noproxy '*' "smtp://127.0.0.1:1025/${1:-localhost}" --mail-from demo@example.test --mail-rcpt local@example.test --upload-file -
echo "Revisa Correo en Lynko."
