# bnet installer: run once at the PC, in an elevated PowerShell 7, from this folder:
#   pwsh -File install.ps1 -Config config.albert.json -TokenFile <file with this PC's token from the lab>
# Re-running it updates the scripts and keeps the token unless a new one is given.
#Requires -Version 7
#Requires -RunAsAdministrator
#   (the token is read from a file so it never lands in shell history or process lists)
param([Parameter(Mandatory)][string]$Config, [string]$TokenFile, [string]$LabIp = '100.125.161.81')
$ErrorActionPreference = 'Stop'

$Code = 'C:\Program Files\bnet'
$Data = 'C:\ProgramData\bnet'
# The tasks run as SYSTEM, which cannot start a per-user Store alias of pwsh (0x80070002): need the machine-wide one.
$pwsh = Join-Path $env:ProgramFiles 'PowerShell\7\pwsh.exe'
if (-not (Test-Path $pwsh)) { throw "PowerShell 7 for all users missing: winget install --id Microsoft.PowerShell --source winget --scope machine" }

# Code: replaced on every run.
New-Item -ItemType Directory -Force $Code | Out-Null
Copy-Item "$PSScriptRoot\*.psm1", "$PSScriptRoot\bnet-agent.ps1", "$PSScriptRoot\bnet-sensor.ps1" $Code -Force

# Data: token and config readable only by SYSTEM and Administrators; session\ writable by the sensor (users).
# session\: the sensor (a normal user) writes, the agent only reads. status\: SYSTEM writes, users read.
# Never the other way round: a user-writable folder that SYSTEM writes into can be redirected.
New-Item -ItemType Directory -Force $Data, "$Data\session", "$Data\status", "$Data\models" | Out-Null
# Well-known SIDs, not names: names are localized (German Windows: Administratoren, Benutzer) and fail there.
icacls $Data /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
if ($LASTEXITCODE) { throw "icacls failed on ${Data}: the token would stay readable for users" }
icacls "$Data\session" /grant '*S-1-5-32-545:(OI)(CI)M' | Out-Null
icacls "$Data\status" /grant '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
if ($LASTEXITCODE) { throw 'icacls failed on session/status' }
Copy-Item $Config "$Data\config.json" -Force
if ($TokenFile) { Set-Content "$Data\token" (Get-Content $TokenFile -Raw).Trim() -NoNewline }
if (-not (Test-Path "$Data\token")) { throw 'No token: pass -TokenFile on the first install.' }

# Ollama for the lab: its own instance on 127.0.0.1:11435, started and stopped only by the agent.
$ollama = (Get-Command ollama -ErrorAction SilentlyContinue).Source
if (-not $ollama) {
    winget install --id Ollama.Ollama --scope machine --silent --accept-package-agreements --accept-source-agreements
    $ollama = (Get-Command ollama).Source
}
$target = (Get-Item $ollama).LinkTarget; if ($target) { $ollama = $target }   # WinGet link -> real file
# winget's machine-scope Ollama can land as the raw release zip named ollama.exe (albert, 2026-12-14):
# unpack it next to the code; BnetJobs.psm1 prefers that copy.
$bytes = [IO.File]::ReadAllBytes($ollama)[0..1]
if ($bytes[0] -eq 0x50 -and $bytes[1] -eq 0x4B -and -not (Test-Path "$Code\ollama\ollama.exe")) {
    [IO.Compression.ZipFile]::ExtractToDirectory($ollama, "$Code\ollama", $true)
}
if (Test-Path "$Code\ollama\ollama.exe") { $ollama = "$Code\ollama\ollama.exe" }
$serve = "set OLLAMA_HOST=127.0.0.1:11435&& set OLLAMA_MODELS=$Data\models&& `"$ollama`" serve"
$sys = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$keep = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1) -AllowStartIfOnBatteries
# Priority 10 = idle: the lab's Ollama (and its runner children) never competes with the person at the PC.
$idle = New-ScheduledTaskSettingsSet -ExecutionTimeLimit 0 -Priority 10 -AllowStartIfOnBatteries
Register-ScheduledTask bnet-ollama -Force -Principal $sys -Settings $idle `
    -Action (New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c $serve") | Out-Null

Register-ScheduledTask bnet-agent -Force -Principal $sys -Settings $keep -Trigger (New-ScheduledTaskTrigger -AtStartup) `
    -Action (New-ScheduledTaskAction -Execute $pwsh -Argument "-NoProfile -NonInteractive -File `"$Code\bnet-agent.ps1`"") | Out-Null

$users = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited
# The sensor can die mid-session (albert 2026-12-16: exit 0xC000013A) and RestartCount only covers failed starts.
# Re-run every 5 min from now on (a repetition on the logon trigger would wait for the next logon);
# the default MultipleInstances=IgnoreNew skips it while one is still running.
$every5 = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 5)
Register-ScheduledTask bnet-sensor -Force -Principal $users -Settings $keep -Trigger (New-ScheduledTaskTrigger -AtLogOn), $every5 `
    -Action (New-ScheduledTaskAction -Execute "$env:WINDIR\System32\conhost.exe" `
        -Argument "--headless `"$pwsh`" -NoProfile -WindowStyle Hidden -File `"$Code\bnet-sensor.ps1`"") | Out-Null
# conhost --headless: Windows 11 hands console programs to Windows Terminal, which ignores -WindowStyle Hidden;
# the friend saw the window and closed it (exit 0xC000013A). Never a visible window on these PCs (owner rule).

# Reachable only through Tailscale.
Get-NetFirewallRule -DisplayName 'bnet-agent' -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName 'bnet-agent' -Direction Inbound -Protocol TCP -LocalPort 47800 `
    -InterfaceAlias 'Tailscale' -RemoteAddress $LabIp -Action Allow | Out-Null   # only the lab router

Stop-ScheduledTask bnet-agent -ErrorAction SilentlyContinue
Start-ScheduledTask bnet-agent
Start-ScheduledTask bnet-sensor   # for the session that is logged in now
"bnet installed. Check: Invoke-RestMethod http://$((& 'C:\Program Files\Tailscale\tailscale.exe' ip -4)[0]):47800/state -Headers @{Authorization='Bearer <token>'}"
