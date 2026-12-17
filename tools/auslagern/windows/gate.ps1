# auslagern gate: the only command the bandit-job SSH user may run (sshd ForceCommand via gate.cmd).
# Windows PowerShell 5.1. Verbs (in SSH_ORIGINAL_COMMAND):
#   ping | busy | probe | chrome-shot <W>x<H> <hash> | chrome-dom <hash>
# chrome-*: stdin is a tar holding in/page.html; stdout is a tar of out/ (shot.png or dom.html).
# Exit: 0 ok, 2 bad command or input, 3 PC busy (or another job runs), 4 job failed.
# Binary data only moves through .NET streams and files, never through the PowerShell pipeline.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Root = 'C:\bandit-job'
$MaxBytes = 50MB

function Say([string]$msg) { [Console]::Error.WriteLine("gate: $msg") }
function Quit([int]$code, [string]$msg) { if ($msg) { Say $msg }; exit $code }

function Get-BusyReason {
    if (Test-Path 'C:\bandit-ai\control\pause.flag') { return 'pause.flag set' }
    if (Test-Path 'C:\bandit-ai') {
        $lock = Get-ChildItem 'C:\bandit-ai' -Recurse -Filter '*.lock' -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($lock) { return "training lock $($lock.FullName)" }
    }
    # Someone at the PC: an active session idle for less than 10 minutes. No quser (Home edition) = assume busy.
    $quser = Join-Path $env:WINDIR 'System32\quser.exe'
    if (-not (Test-Path $quser)) { return 'quser missing, cannot see the user' }
    $ErrorActionPreference = 'Continue'
    $lines = & $quser 2>$null
    $ErrorActionPreference = 'Stop'
    foreach ($l in $lines) {
        # USERNAME SESSIONNAME ID STATE IDLE LOGON; state is localized (Active/Aktiv).
        if ($l -match '\s\d+\s+(Active|Aktiv)\s+(\S+)\s') {
            $idle = $Matches[2]
            $min = if ($idle -match '^(none|Kein|\.)$') { 0 }
                   elseif ($idle -match '^\d+$') { [int]$idle }
                   elseif ($idle -match '^(\d+):(\d+)$') { [int]$Matches[1] * 60 + [int]$Matches[2] }
                   elseif ($idle -match '^\d+\+') { 99999 }
                   else { 0 }
            if ($min -lt 10) { return "user active (idle $idle)" }
        }
    }
    return $null
}

function Copy-Capped([IO.Stream]$from, [IO.Stream]$to, [long]$max) {
    $buf = New-Object byte[] 65536
    $total = 0L
    while (($n = $from.Read($buf, 0, $buf.Length)) -gt 0) {
        $total += $n
        if ($total -gt $max) { return $false }
        $to.Write($buf, 0, $n)
    }
    return $true
}

function Invoke-Tar([string[]]$TarArgs, [string]$Dir) {
    $p = Start-Process -FilePath (Join-Path $env:WINDIR 'System32\tar.exe') -ArgumentList $TarArgs -NoNewWindow -Wait -PassThru `
        -RedirectStandardOutput "$Dir\tar.out" -RedirectStandardError "$Dir\tar.err"
    return $p.ExitCode -eq 0
}

function Send-File([string]$path) {
    $out = [Console]::OpenStandardOutput()
    $f = [IO.File]::OpenRead($path)
    try { $f.CopyTo($out); $out.Flush() } finally { $f.Dispose() }
}

function Find-Chrome {
    foreach ($base in $env:ProgramFiles, ${env:ProgramFiles(x86)}) {
        $c = Join-Path $base 'Google\Chrome\Application\chrome.exe'
        if ($base -and (Test-Path $c)) { return $c }
    }
    return $null
}

$cmd = "$env:SSH_ORIGINAL_COMMAND".Trim()
$hash = '[A-Za-z0-9=&_.+-]{0,200}'
if ($cmd -ceq 'ping') { [Console]::Out.Write("ok`n"); exit 0 }
if ($cmd -ceq 'busy') {
    $why = Get-BusyReason
    if ($why) { Say $why; [Console]::Out.Write("busy`n") } else { [Console]::Out.Write("free`n") }
    exit 0
}
if ($cmd -ceq 'probe') { $verb = 'probe' }
elseif ($cmd -cmatch "^chrome-shot (\d{1,4})x(\d{1,4})(?: ($hash))?\z") {
    $verb = 'shot'; $w = [int]$Matches[1]; $h = [int]$Matches[2]; $frag = "$($Matches[3])"
    if ($w -lt 1 -or $h -lt 1 -or $w -gt 4000 -or $h -gt 4000) { Quit 2 'size out of range' }
}
elseif ($cmd -cmatch "^chrome-dom(?: ($hash))?\z") { $verb = 'dom'; $frag = "$($Matches[1])" }
else { Quit 2 'unknown command' }

if ($verb -ne 'probe') { $why = Get-BusyReason; if ($why) { Quit 3 "busy: $why" } }

# One job at a time: an exclusive handle, released by Windows even if this process dies.
try { $lock = [IO.File]::Open("$Root\work\job.lock", 'OpenOrCreate', 'ReadWrite', 'None') }
catch { Quit 3 'another job runs' }

$dir = Join-Path "$Root\work" ([guid]::NewGuid().ToString('N'))
$code = 0
try {
    New-Item -ItemType Directory -Path $dir, "$dir\out" | Out-Null
    if ($verb -eq 'probe') {
        if (-not (Invoke-Tar @('-cf', "$dir\a.tar", '-C', "$Root\gpu-test", '.') $dir)) { Quit 4 'no gpu-test to send' }
        Send-File "$dir\a.tar"
        return
    }

    $f = [IO.File]::Create("$dir\in.tar")
    try { $ok = Copy-Capped ([Console]::OpenStandardInput()) $f $MaxBytes } finally { $f.Dispose() }
    if (-not $ok) { Quit 2 'input over 50 MB' }
    # bsdtar refuses absolute and .. member names unless -P is given.
    if (-not (Invoke-Tar @('-xf', "$dir\in.tar", '-C', $dir) $dir)) { Quit 2 'input is no valid tar' }
    Remove-Item "$dir\in.tar"
    $page = "$dir\in\page.html"
    if (-not (Test-Path $page -PathType Leaf)) { Quit 2 'input lacks in/page.html' }
    $size = (Get-ChildItem $dir -Recurse -File | Measure-Object Length -Sum).Sum
    if ($size -gt $MaxBytes) { Quit 2 'unpacked input over 50 MB' }

    $chrome = Find-Chrome
    if (-not $chrome) { Quit 4 'Chrome not installed' }
    $url = 'file:///' + ($page -replace '\\', '/') + '#' + $frag
    $flags = "--headless=new --use-angle=swiftshader --enable-unsafe-swiftshader --no-first-run --disable-extensions " +
             "--virtual-time-budget=8000 --user-data-dir=`"$dir\profile`""
    if ($verb -eq 'shot') { $flags += " --screenshot=`"$dir\out\shot.png`" --window-size=$w,$h" } else { $flags += ' --dump-dom' }
    # start /low: Chrome and every child start at low priority. cmd is the tree root we kill on timeout.
    $p = Start-Process -FilePath "$env:WINDIR\System32\cmd.exe" -NoNewWindow -PassThru `
        -ArgumentList "/c start `"`" /low /b /wait `"$chrome`" $flags `"$url`"" `
        -RedirectStandardOutput "$dir\out\dom.html" -RedirectStandardError "$dir\chrome.err"
    if (-not $p.WaitForExit(120000)) {
        & "$env:WINDIR\System32\taskkill.exe" /PID $p.Id /T /F 2>$null | Out-Null
        Quit 4 'Chrome timed out after 120 s'
    }
    if ($verb -eq 'shot') {
        Remove-Item "$dir\out\dom.html" -ErrorAction SilentlyContinue
        if (-not (Test-Path "$dir\out\shot.png")) { Quit 4 'Chrome wrote no screenshot' }
    } elseif ((Get-Item "$dir\out\dom.html").Length -eq 0) { Quit 4 'Chrome dumped no DOM' }

    if (-not (Invoke-Tar @('-cf', "$dir\a.tar", '-C', "$dir\out", '.') $dir)) { Quit 4 'packing the result failed' }
    Send-File "$dir\a.tar"
}
catch { $code = 4; Say "error: $_" }
finally {
    $lock.Dispose()
    Remove-Item $dir -Recurse -Force -ErrorAction SilentlyContinue
}
exit $code
