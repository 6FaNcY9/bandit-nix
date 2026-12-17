# Shared by install.ps1 and uninstall.ps1 (dot-sourced). Windows PowerShell 5.1.
$SshdConfig = Join-Path $env:ProgramData 'ssh\sshd_config'
$Begin = '# BEGIN bandit-job'
$End = '# END bandit-job'

function Get-SshdExe {
    $svc = Get-CimInstance Win32_Service -Filter "Name='sshd'"
    if (-not $svc) { throw 'OpenSSH server (service sshd) is not installed' }
    return ($svc.PathName -replace '^"([^"]+)".*$', '$1' -replace '^(\S+\.exe).*$', '$1')
}

$KeyFile = Join-Path $env:ProgramData 'ssh\bandit-job_authorized_keys'   # = __PROGRAMDATA__/ssh/... in sshd_config
$BnetSession = 'C:\ProgramData\bnet\session'   # bnet-sensor.ps1 writes session.json here

# C:\bandit-ai and every dir below it with a protected ACL (e.g. control\): an inherited grant never reaches
# those, so bandit-job's list right is set on each. Links are skipped, they may point outside.
function Get-AiGrantDirs {
    if (-not (Test-Path 'C:\bandit-ai')) { return @() }
    $sub = Get-ChildItem 'C:\bandit-ai' -Recurse -Directory -Force -Attributes '!ReparsePoint' -ErrorAction SilentlyContinue |
        Where-Object { (Get-Acl -LiteralPath $_.FullName).AreAccessRulesProtected } | ForEach-Object { $_.FullName }
    return @('C:\bandit-ai') + @($sub)
}

# The config lines without our marked block. A half block (BEGIN without END, nested, END alone) throws:
# dropping everything after a lone BEGIN would also drop `Match Group administrators` and lock admins out.
function Get-ConfigWithoutBlock([string]$Path = $SshdConfig) {
    $out = New-Object System.Collections.Generic.List[string]
    $inBlock = $false
    foreach ($l in [IO.File]::ReadAllLines($Path)) {
        if ($l -eq $Begin) { if ($inBlock) { throw "nested '$Begin' in $Path" }; $inBlock = $true; continue }
        if ($l -eq $End) { if (-not $inBlock) { throw "'$End' without '$Begin' in $Path" }; $inBlock = $false; continue }
        if (-not $inBlock) { $out.Add($l) }
    }
    if ($inBlock) { throw "'$Begin' without '$End' in $Path; fix the file by hand" }
    return , $out
}

function Get-AdminMatchCount([string]$Path) {
    @([IO.File]::ReadAllLines($Path) | Where-Object { $_ -match '^\s*Match\s+Group\s+administrators' }).Count
}

function Test-AdminMatchKept([string]$Backup) { (Get-AdminMatchCount $SshdConfig) -eq (Get-AdminMatchCount $Backup) }

function Get-SshdPort {
    $l = [IO.File]::ReadAllLines($SshdConfig) | Where-Object { $_ -match '^\s*Port\s+(\d+)\s*$' } | Select-Object -First 1
    if ($l -and $l -match '^\s*Port\s+(\d+)') { return [int]$Matches[1] }
    return 22
}

# UTF-8 without BOM: a BOM in sshd_config breaks sshd.
function Write-Config([string[]]$lines) { [IO.File]::WriteAllLines($SshdConfig, $lines) }

function Test-SshdConfig {
    $exe = Get-SshdExe
    $ErrorActionPreference = 'Continue'
    $msg = & $exe -t -f $SshdConfig 2>&1 | Out-String
    $ok = $LASTEXITCODE -eq 0
    $ErrorActionPreference = 'Stop'
    if (-not $ok) { Write-Host "sshd -t: $msg" }
    return $ok
}

# Restart sshd from a SYSTEM scheduled task: the restart may end the pc-admin SSH session that runs us,
# and the task still checks the service and its port and puts the backup back if sshd does not come up.
function Restart-SshdSafely([string]$Backup) {
    $port = Get-SshdPort
    $script = Join-Path $env:ProgramData 'ssh\bandit-job-restart.ps1'
    $log = Join-Path $env:ProgramData 'ssh\bandit-job-restart.log'
    Remove-Item $log -ErrorAction SilentlyContinue
    Set-Content -Path $script -Encoding ASCII -Value @"
`$cfg = '$SshdConfig'; `$bak = '$Backup'
function Up { (Get-Service sshd).Status -eq 'Running' -and (Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue) }
try { Restart-Service sshd -Force -ErrorAction Stop } catch {}
Start-Sleep -Seconds 3
if (Up) { `$r = 'OK   sshd restarted, port $port listening' }
else {
    Copy-Item `$bak `$cfg -Force
    try { Restart-Service sshd -Force -ErrorAction Stop } catch { Start-Service sshd -ErrorAction SilentlyContinue }
    Start-Sleep -Seconds 3
    `$r = if (Up) { 'FAIL sshd did not come up with the new config; backup restored, sshd running' } else { 'FAIL sshd down even with the backup config' }
}
Set-Content -Path '$log' -Value `$r
schtasks.exe /Delete /TN bandit-job-sshd-restart /F | Out-Null
"@
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$script`""
    $principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName 'bandit-job-sshd-restart' -Action $action -Principal $principal -Settings $settings -Force | Out-Null
    Start-ScheduledTask -TaskName 'bandit-job-sshd-restart'
    for ($i = 0; $i -lt 30 -and -not (Test-Path $log); $i++) { Start-Sleep -Seconds 1 }
    if (Test-Path $log) { return (Get-Content $log -Raw).Trim() }
    return "FAIL no answer from the restart task after 30 s; see $log"
}
