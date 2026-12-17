#!/bin/sh
# nix shell nixpkgs#powershell -c sh tools/auslagern/test_gate.sh
# The Windows gate's pure checks under pwsh on Linux (dot-sourced, no Windows, no network):
# quser parsing, plain-tar magic, link detection, sshd_config block stripping, verb parsing.
set -u
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir "$t/src" "$t/plain" "$t/linked" "$t/win"
echo hi > "$t/src/page.html"
tar -cf "$t/gnu.tar" -C "$t/src" page.html
tar --format=pax -cf "$t/pax.tar" -C "$t/src" page.html
gzip -c "$t/gnu.tar" > "$t/gz.tar"
echo short > "$t/short.tar"
echo x > "$t/plain/a"; ln -s / "$t/linked/up"
cat > "$t/half" <<'C'
Port 2222
# BEGIN bandit-job
Match User bandit-job
Match Group administrators
C
cat > "$t/good" <<'C'
Port 2222
# BEGIN bandit-job
Match User bandit-job
# END bandit-job
Match Group administrators
       AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys
C
cat > "$t/t.ps1" <<'P'
param($T, $Here)
$fail = 0
function Check([string]$name, [bool]$ok) { if ($ok) { "ok   $name" } else { "FAIL $name"; $script:fail = 1 } }
. "$Here/windows/gate.ps1"
$h = ' USERNAME              SESSIONNAME        ID  STATE   IDLE TIME  LOGON TIME'
Check 'quser: header only is busy' ([bool](Get-QuserBusy @($h)))
Check 'quser: nothing at all is busy' ([bool](Get-QuserBusy @()))
Check 'quser: active, idle none is busy' ([bool](Get-QuserBusy @($h, '>vino                  console             1  Active      none   12/17/2026 8:00 AM')))
Check 'quser: Aktiv, idle Kein is busy' ([bool](Get-QuserBusy @($h, '>vino                  console             1  Aktiv       Kein   17.12.2026 08:00')))
Check 'quser: active, idle 9 is busy' ([bool](Get-QuserBusy @($h, ' vino  console  1  Active  9  12/17/2026 8:00 AM')))
Check 'quser: active, idle 15 is free' (-not (Get-QuserBusy @($h, ' vino  console  1  Active  15  12/17/2026 8:00 AM')))
Check 'quser: active, idle 1:05 is free' (-not (Get-QuserBusy @($h, ' vino  console  1  Active  1:05  12/17/2026 8:00 AM')))
Check 'quser: active, idle 2+03:00 is free' (-not (Get-QuserBusy @($h, ' vino  console  1  Active  2+03:00  12/17/2026 8:00 AM')))
Check 'quser: unknown state counts (Conn, idle none) busy' ([bool](Get-QuserBusy @($h, ' vino  rdp-tcp#0  2  Conn  none  12/17/2026 8:00 AM')))
Check 'quser: unreadable idle is busy' ([bool](Get-QuserBusy @($h, ' vino  console  1  Active  ??  12/17/2026 8:00 AM')))
Check 'quser: unreadable line is busy' ([bool](Get-QuserBusy @($h, 'garbage')))
Check 'quser: only disconnected sessions is free' (-not (Get-QuserBusy @($h, ' vino                      2  Disc   5  12/17/2026 8:00 AM', ' albert  3  Getrennt  1  17.12.2026 08:00')))
Check 'quser: disconnected plus active is busy' ([bool](Get-QuserBusy @($h, ' vino  2  Disc  5  x', ' albert  console  3  Active  none  x')))
Check 'tar: GNU tar passes' (Test-PlainTar "$T/gnu.tar")
Check 'tar: pax/ustar passes' (Test-PlainTar "$T/pax.tar")
Check 'tar: gzip is refused' (-not (Test-PlainTar "$T/gz.tar"))
Check 'tar: short file is refused' (-not (Test-PlainTar "$T/short.tar"))
Check 'links: plain dir has none' (-not (Test-HasReparse "$T/plain"))
Check 'links: a symlink is found' (Test-HasReparse "$T/linked")
$env:ProgramData = "$T/win"
. "$Here/windows/common.ps1"
$threw = $false; try { Get-ConfigWithoutBlock "$T/half" | Out-Null } catch { $threw = $true }
Check 'sshd_config: BEGIN without END throws' $threw
$l = Get-ConfigWithoutBlock "$T/good"
Check 'sshd_config: block stripped, admin Match kept' (($l -join '|') -eq 'Port 2222|Match Group administrators|       AuthorizedKeysFile __PROGRAMDATA__/ssh/administrators_authorized_keys')
Check 'sshd_config: admin Match counted' ((Get-AdminMatchCount "$T/good") -eq 1)
$SshdConfig = "$T/good"
Check 'sshd_config: Port read' ((Get-SshdPort) -eq 2222)
exit $fail
P
fail=0
pwsh -NoProfile -File "$t/t.ps1" "$t" "$here" || fail=1
run() { SSH_ORIGINAL_COMMAND="$1" WINDIR="$t/win" pwsh -NoProfile -File "$here/windows/gate.ps1" </dev/null 2>/dev/null; }
verb() { out=$(run "$1"); code=$?; if [ "$code" = "$2" ]; then echo "ok   gate '$1' exits $2"; else echo "FAIL gate '$1' exits $code, want $2"; fail=1; fi; }
verb ping 0
verb 'rm -rf /' 2
verb 'chrome-dom a b' 2
verb 'chrome-dom $(id)' 2
verb 'chrome-shot 5000x10 a' 2
verb 'PING' 2
verb 'chrome-shot 800x600 a=b&c' 3   # no quser.exe under the fake WINDIR: busy
[ "$(run busy)" = busy ] && echo "ok   gate busy answers busy without quser" || { echo "FAIL gate busy"; fail=1; }
exit $fail
