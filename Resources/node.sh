#!/bin/bash
set -euo pipefail
export PATH="$(dirname "$1"):/opt/local/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
case "$2" in
 version) "$1" --version; npm --version;;
 install) exec npm install;;
 build) exec npm run build;;
 dev) exec npm run dev -- --host 127.0.0.1;;
 *) exit 64;;
esac
