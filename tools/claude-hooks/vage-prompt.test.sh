#!/usr/bin/env bash
set -euo pipefail
h="$(dirname "$0")/vage-prompt.py"
run() { jq -n --arg p "$1" '{prompt:$p}' | python3 "$h"; }
yes_() { run "$1" | grep -q prompt-verbessern || { echo "FAIL soll triggern: $1"; exit 1; }; }
no_() { [ -z "$(run "$1")" ] || { echo "FAIL soll nicht triggern: $1"; exit 1; }; }
yes_ "mach das besser"
no_ "führe die Hook-Tests aus"
no_ "prüfe /home/vino/x.sh"
no_ "#roh mach das besser"
no_ 'mach `foo` besser'
no_ 'mach C:\x besser'
no_ '[Image #1]'
yes_ 'mach das und/oder besser'
no_ '/home/vino/x.sh'
no_ 'schau ~/x.sh an'
echo "ok: 10 checks"
