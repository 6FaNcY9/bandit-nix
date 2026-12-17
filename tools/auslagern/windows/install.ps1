# auslagern installer for a gaming PC (albert, slayer). Idempotent. Windows PowerShell 5.1, as admin:
#   pc-admin run <pc> tools/auslagern/windows install.ps1
# Creates the hidden local user bandit-job whose only SSH command is C:\bandit-job\gate.cmd,
# fills C:\bandit-job, adds a marked Match block to sshd_config and restarts sshd last (with rollback).
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Here = $PSScriptRoot
. "$Here\common.ps1"
$User = 'bandit-job'
$Root = 'C:\bandit-job'
$Sys = '*S-1-5-18'; $Admins = '*S-1-5-32-544'   # SIDs: group names are localized (Administratoren)
$summary = New-Object System.Collections.Generic.List[string]
function Note([string]$s) { $summary.Add($s); Write-Host $s }

# 0. The public key must be real before anything changes.
$pub = (Get-Content "$Here\bandit-job.pub" -Raw).Trim()
if ($pub -match 'PLACEHOLDER' -or $pub -notmatch '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp\d+) [A-Za-z0-9+/=]+( \S+)?$') {
    throw 'bandit-job.pub still holds the placeholder (or is no single public key line); paste the key first'
}
if (-not (Test-Path $SshdConfig)) { throw "OpenSSH server missing (no $SshdConfig)" }
$null = Get-ConfigWithoutBlock   # throws on a half block before anything changes

# 1. User with a random throwaway password (nobody ever logs on with it), hidden from the logon screen.
$bytes = New-Object byte[] 24; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$plain = [Convert]::ToBase64String($bytes) + 'aA1!'
$pw = ConvertTo-SecureString $plain -AsPlainText -Force
$u = Get-LocalUser -Name $User -ErrorAction SilentlyContinue
if ($u) { Set-LocalUser -Name $User -Password $pw }
else {
    New-LocalUser -Name $User -Password $pw -PasswordNeverExpires -UserMayNotChangePassword -AccountNeverExpires `
        -Description 'auslagern: headless Chrome via ssh gate' | Out-Null
    $u = Get-LocalUser -Name $User
}
Note "OK   user $User"
$hide = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList'
New-Item -Path $hide -Force | Out-Null
New-ItemProperty -Path $hide -Name $User -Value 0 -PropertyType DWord -Force | Out-Null

# 2. Try to create the profile now (else Windows makes it at the first SSH logon). The key does not depend
#    on it: sshd reads it from $KeyFile (AuthorizedKeysFile in our Match block).
$sid = $u.SID.Value
$prof = Get-CimInstance Win32_UserProfile -Filter "SID='$sid'"
if (-not $prof) {
    try {
        $cred = New-Object Management.Automation.PSCredential($User, $pw)
        Start-Process -FilePath "$env:WINDIR\System32\cmd.exe" -ArgumentList '/c exit' -Credential $cred -LoadUserProfile `
            -WorkingDirectory $env:WINDIR -Wait -WindowStyle Hidden
    } catch { Write-Host "profile logon failed: $_" }
    $prof = Get-CimInstance Win32_UserProfile -Filter "SID='$sid'"
}
if ($prof) { Note "OK   profile $($prof.LocalPath)" } else { Note 'WARN no profile yet; Windows creates it at the first SSH logon' }
$plain = $null

# 3. Key file: tailnet sources only, no forwarding or pty; owned by and writable for SYSTEM/Administrators only.
[IO.File]::WriteAllText($KeyFile, "restrict,from=`"100.64.0.0/10`" $pub`n")
icacls $KeyFile /setowner $Admins | Out-Null
icacls $KeyFile /inheritance:r /grant:r "${Sys}:F" "${Admins}:F" | Out-Null
if ($LASTEXITCODE) { throw "icacls failed on $KeyFile" }
Note "OK   $KeyFile (restrict, from 100.64.0.0/10)"

# 4. C:\bandit-job: gate read+exec for bandit-job, writable only by SYSTEM/Administrators; work\ writable by bandit-job.
New-Item -ItemType Directory -Path $Root, "$Root\work", "$Root\gpu-test" -Force | Out-Null
Copy-Item "$Here\gate.cmd", "$Here\gate.ps1" $Root -Force
icacls $Root /inheritance:r /grant:r "${Sys}:(OI)(CI)F" "${Admins}:(OI)(CI)F" "${User}:(OI)(CI)RX" | Out-Null
icacls "$Root\work" /grant "${User}:(OI)(CI)M" | Out-Null
if ($LASTEXITCODE) { throw "icacls failed on $Root" }
Note "OK   $Root"
# The gate looks for pause.flag and *.lock under C:\bandit-ai: list names only, never read the files.
$aiDirs = @(Get-AiGrantDirs)
foreach ($d in $aiDirs) {
    # S (synchronize) and RA are needed to open a dir for listing; without OI no file content is readable.
    icacls $d /grant "${User}:(CI)(RD,X,RA,S)" | Out-Null
    if ($LASTEXITCODE) { throw "icacls failed on $d" }
}
if ($aiDirs) { Note "OK   bandit-job may list C:\bandit-ai ($($aiDirs.Count) dirs incl. protected ones)" }
# Presence: read the bnet sensor's session.json (new files in session\ inherit this).
if (Test-Path $BnetSession) {
    icacls $BnetSession /grant "${User}:(OI)(CI)RX" | Out-Null
    if ($LASTEXITCODE) { throw "icacls failed on $BnetSession" }
    Note "OK   bandit-job may read $BnetSession"
} else { Note 'WARN no bnet session.json: presence falls back to quser (none on Windows Home = always busy)' }
if (-not (Test-Path "$env:WINDIR\System32\quser.exe")) { Note 'WARN no quser.exe: the gate will always answer busy' }

# 5. Chrome GPU test (chrome://gpu three ways) for `auslagern --probe`.
$chrome = @($env:ProgramFiles, ${env:ProgramFiles(x86)}) | Where-Object { $_ } |
    ForEach-Object { Join-Path $_ 'Google\Chrome\Application\chrome.exe' } | Where-Object { Test-Path $_ } | Select-Object -First 1
if ($chrome) {
    $tests = [ordered]@{ 'plain' = ''; 'swiftshader' = '--use-angle=swiftshader --enable-unsafe-swiftshader'; 'd3d11-warp' = '--use-angle=d3d11-warp' }
    foreach ($name in $tests.Keys) {
        $prof_ = Join-Path $env:TEMP "bandit-job-gpu-$name"
        $p = Start-Process -FilePath $chrome -NoNewWindow -PassThru -RedirectStandardOutput "$Root\gpu-test\$name.html" `
            -RedirectStandardError "$Root\gpu-test\$name.err" `
            -ArgumentList "--headless=new $($tests[$name]) --no-first-run --disable-extensions --virtual-time-budget=5000 --user-data-dir=`"$prof_`" --dump-dom chrome://gpu"
        if (-not $p.WaitForExit(60000)) { try { & taskkill.exe /PID $p.Id /T /F 2>$null | Out-Null } catch {} }
        Remove-Item $prof_ -Recurse -Force -ErrorAction SilentlyContinue
    }
    Note "OK   gpu test in $Root\gpu-test"
} else { Note 'WARN Chrome not installed: chrome-* jobs will fail' }

# 6. sshd_config: back up, put our block before `Match Group administrators`, test. Restart is the last step.
$bak = "$SshdConfig.bandit-job-$(Get-Date -Format yyyyMMdd-HHmmss).bak"
Copy-Item $SshdConfig $bak
$lines = Get-ConfigWithoutBlock
if ($lines | Where-Object { $_ -match '^\s*(AllowUsers|AllowGroups)\s' }) { Note 'WARN sshd_config has AllowUsers/AllowGroups: bandit-job may need to be added there' }
$block = @(
    $Begin
    'Match User bandit-job'
    '    ForceCommand C:\bandit-job\gate.cmd'
    '    AllowTcpForwarding no'
    '    PermitTTY no'
    '    X11Forwarding no'
    '    AuthenticationMethods publickey'
    '    AuthorizedKeysFile __PROGRAMDATA__/ssh/bandit-job_authorized_keys'
    $End
)
$at = -1
for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*Match\s+Group\s+administrators') { $at = $i; break } }
if ($at -lt 0) { $lines.AddRange([string[]]$block) } else { $lines.InsertRange($at, [string[]]$block) }
Write-Config $lines
if (-not (Test-AdminMatchKept $bak)) {
    Copy-Item $bak $SshdConfig -Force
    Note 'FAIL the edit changed the `Match Group administrators` lines: backup restored, sshd NOT restarted'
    exit 1
}
if (-not (Test-SshdConfig)) {
    Copy-Item $bak $SshdConfig -Force
    Note "FAIL sshd_config test failed: backup restored, sshd NOT restarted"
    exit 1
}
Note "OK   sshd_config block added (backup $bak)"

$r = Restart-SshdSafely $bak
Note $r
Write-Host "`n--- summary ---"; $summary | ForEach-Object { Write-Host $_ }
if ($r -like 'FAIL*') { exit 1 }
