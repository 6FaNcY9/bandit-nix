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
$now = [DateTime]::UtcNow
function S($ago, $idle, $locked, $full) {
    @{ Time = $now.AddSeconds(-$ago).ToString('o'); SessionActive = $true; Locked = $locked; InputIdleSec = $idle; Fullscreen = $full; MediaPlaying = $false } |
        ConvertTo-Json -Compress
}
Check 'session: fresh, idle 10 min is free' (-not (Get-SessionBusy (S 5 600 $false $false) $now))
Check 'session: fresh, active is busy' ([bool](Get-SessionBusy (S 5 30 $false $false) $now))
Check 'session: fullscreen is busy even idle' ([bool](Get-SessionBusy (S 5 900 $false $true) $now))
Check 'session: locked is free even with recent input' (-not (Get-SessionBusy (S 5 3 $true $false) $now))
Check 'session: stale (2 min old) is busy' ([bool](Get-SessionBusy (S 120 900 $true $false) $now))
Check 'session: from the future is busy' ([bool](Get-SessionBusy (S -120 900 $true $false) $now))
Check 'session: garbage is busy' ([bool](Get-SessionBusy 'not json{' $now))
Check 'session: missing Locked is busy' ([bool](Get-SessionBusy ('{"Time":"' + $now.ToString('o') + '","InputIdleSec":900,"Fullscreen":false}') $now))
Check 'session: idle not a number is busy' ([bool](Get-SessionBusy (S 5 'x' $false $false) $now))
$local = @{ Time = (Get-Date).ToString('o'); Locked = $false; InputIdleSec = 900; Fullscreen = $false } | ConvertTo-Json -Compress
Check 'session: local time with offset (as the sensor writes it) is read' (-not (Get-SessionBusy $local $now))
New-Item -ItemType Directory "$T/ai/control", "$T/ai/data" | Out-Null
S 1 900 $false $false | Set-Content "$T/session.json"
Check 'busy: idle session, no locks is free' (-not (Get-BusyReason "$T/ai" "$T/session.json"))
New-Item "$T/ai/data/train.lock" | Out-Null
Check 'busy: a *.lock is busy' ([bool](Get-BusyReason "$T/ai" "$T/session.json"))
Remove-Item "$T/ai/data/train.lock"
New-Item "$T/ai/control/pause.flag" | Out-Null
Check 'busy: pause.flag is busy' ([bool](Get-BusyReason "$T/ai" "$T/session.json"))
Remove-Item "$T/ai/control/pause.flag"
chmod 000 "$T/ai/data"
Check 'busy: an unreadable dir under bandit-ai is busy' ([bool](Get-BusyReason "$T/ai" "$T/session.json"))
chmod 755 "$T/ai/data"
$env:WINDIR = "$T/win"
Check 'busy: no session.json and no quser is busy' ([bool](Get-BusyReason "$T/ai" "$T/none.json" (Get-Process -Id $PID).ProcessName))
Check 'busy: nobody logged on (no shell process) is free' (-not (Get-BusyReason "$T/ai" "$T/none.json" 'no-such-shell'))
S 120 900 $true $false | Set-Content "$T/stale.json"
Check 'busy: stale session.json, user logged on, no quser is busy' ([bool](Get-BusyReason "$T/ai" "$T/stale.json" (Get-Process -Id $PID).ProcessName))
function Test-Path { throw 'Zugriff verweigert' }
$r = Get-BusyReason "$T/ai" "$T/session.json"
Check 'busy: a throwing Test-Path is busy, not a crash' ($r -like 'busy check failed*')
Remove-Item function:Test-Path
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
