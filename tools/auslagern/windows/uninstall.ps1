# Removes everything install.ps1 made. Windows PowerShell 5.1, as admin:
#   pc-admin run <pc> tools/auslagern/windows uninstall.ps1
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
. "$PSScriptRoot\common.ps1"
$User = 'bandit-job'

# sshd_config first: strip our block, test; on a failed test put the file back and change nothing else.
$bak = "$SshdConfig.bandit-job-uninstall-$(Get-Date -Format yyyyMMdd-HHmmss).bak"
Copy-Item $SshdConfig $bak
Write-Config (Get-ConfigWithoutBlock)   # throws on a half block before writing
if (-not (Test-AdminMatchKept $bak)) {
    Copy-Item $bak $SshdConfig -Force
    Write-Host 'FAIL removing the block changed the `Match Group administrators` lines: file restored, nothing removed'
    exit 1
}
if (-not (Test-SshdConfig)) {
    Copy-Item $bak $SshdConfig -Force
    Write-Host 'FAIL sshd_config test failed after removing the block: file restored, nothing removed'
    exit 1
}
Write-Host "OK   block removed from sshd_config (backup $bak)"

$u = Get-LocalUser -Name $User -ErrorAction SilentlyContinue
if ($u) {
    foreach ($d in @(Get-AiGrantDirs) + @($BnetSession)) {   # while the name still resolves
        if (Test-Path $d) { icacls $d /remove $User | Out-Null }
    }
    Get-CimInstance Win32_UserProfile -Filter "SID='$($u.SID.Value)'" | Remove-CimInstance   # profile folder + registry
    Remove-LocalUser -Name $User
}
# rd /s does not follow junctions or directory symlinks; PS 5.1 Remove-Item -Recurse does.
if (Test-Path 'C:\bandit-job') { try { & "$env:WINDIR\System32\cmd.exe" /c rd /s /q "C:\bandit-job" 2>$null | Out-Null } catch {} }
Remove-Item $KeyFile -Force -ErrorAction SilentlyContinue
Remove-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon\SpecialAccounts\UserList' -Name $User -ErrorAction SilentlyContinue
Write-Host "OK   user, profile, C:\bandit-job, key file and registry value removed"

$r = Restart-SshdSafely $bak
Write-Host $r
if ($r -like 'FAIL*') { exit 1 }
