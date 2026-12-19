#!/bin/bash
cd "$(dirname "$0")"
export PATH="$HOME/.cargo/bin:/opt/local/bin:/opt/local/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
{
  sw_vers
  uname -m
  xcrun swiftc --version
  cargo --version
  if [[ -x /opt/local/bin/port ]]; then /opt/local/bin/port version; fi
  /bin/bash Resources/diagnostics.sh "${1:-php}"
  if [[ -f Compilacion.log ]]; then tail -100 Compilacion.log; fi
} 2>&1 | sed "s|$HOME|~|g" | tee Diagnostico.txt
