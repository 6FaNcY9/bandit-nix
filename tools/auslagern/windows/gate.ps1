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

# Never throws: any error while looking (access denied, bad file) is itself a reason to stay away.
function Get-BusyReason([string]$AiDir = 'C:\bandit-ai', [string]$SessionFile = 'C:\ProgramData\bnet\session\session.json', [string]$Shell = 'explorer') {
    try {
        if (Test-Path -LiteralPath (Join-Path $AiDir 'control\pause.flag')) { return 'pause.flag set' }
        if (Test-Path -LiteralPath $AiDir) {
            $err = $null
            $lock = Get-ChildItem -LiteralPath $AiDir -Recurse -Force -Filter '*.lock' -ErrorAction SilentlyContinue -ErrorVariable err |
                Select-Object -First 1
            if ($lock) { return "training lock $($lock.FullName)" }
            if ($err) { return "cannot see all of ${AiDir} ($($err.Count) errors): " + (($err | Select-Object -First 3 | ForEach-Object { "$($_.TargetObject) [$($_.CategoryInfo.Reason)]" }) -join '; ') }
        }
        # Someone at the PC: the bnet sensor's session.json first; quser where bnet is missing or its sensor is stale.
        $stale = $null
        if (Test-Path -LiteralPath $SessionFile) {
            $r = Get-SessionBusy ([IO.File]::ReadAllText($SessionFile)) ([DateTime]::UtcNow)
            if ($r -notlike 'session.json stale*') { return $r }
            $stale = $r
        }
        # No desktop shell in any session = nobody logged on, nobody to disturb (process names are visible to non-admins).
        if (-not (Get-Process -Name $Shell -ErrorAction SilentlyContinue)) { return $null }
        $quser = Join-Path "$env:WINDIR" 'System32\quser.exe'
        if (-not (Test-Path -LiteralPath $quser)) { return $(if ($stale) { $stale } else { 'neither bnet session.json nor quser: cannot see the user' }) }
        $ErrorActionPreference = 'Continue'
        $lines = @(& $quser 2>$null)
        $ErrorActionPreference = 'Stop'
        return Get-QuserBusy $lines
    } catch { return "busy check failed: $($_.Exception.Message)" }
}

# bnet-sensor.ps1 writes {Time ('o'), SessionActive, Locked, InputIdleSec, Fullscreen, MediaPlaying} every 5 s.
# Free only when fresh (60 s), not fullscreen, and locked or idle for 10 min (bnet BnetState.psm1 IdleAfterSec 600).
function Get-SessionBusy([string]$json, [DateTime]$nowUtc) {
    try { $s = $json | ConvertFrom-Json } catch { return 'session.json unreadable' }
    if ($null -eq $s -or $null -eq $s.Time -or $null -eq $s.InputIdleSec -or $s.Fullscreen -isnot [bool] -or $s.Locked -isnot [bool]) {
        return 'session.json incomplete'
    }
    try {
        # PS 7 turns ISO strings into DateTime itself, PS 5.1 leaves a string.
        $t = if ($s.Time -is [DateTime]) { $s.Time.ToUniversalTime() }
             else { [DateTimeOffset]::Parse([string]$s.Time, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime }
    } catch { return 'session.json time unreadable' }
    if ([Math]::Abs(($nowUtc - $t).TotalSeconds) -gt 60) { return 'session.json stale (bnet sensor not running?)' }
    if ($s.Fullscreen -eq $true) { return 'fullscreen app' }
    $idle = 0.0
    if (-not [double]::TryParse([string]$s.InputIdleSec, [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$idle)) {
        return 'session.json idle time unreadable'
    }
    if ($s.Locked -eq $true -or $idle -ge 600) { return $null }
    return "user active (idle $($s.InputIdleSec) s)"
}

# quser lines (first is the header): USERNAME [SESSIONNAME] ID STATE IDLE LOGON, state and idle localized.
# Fails closed: disconnected sessions are ignored, every other session counts unless idle 10 min or more,
# and any line or idle value we cannot read means busy.
function Get-QuserBusy([string[]]$lines) {
    $sessions = 0
    foreach ($l in @($lines | Select-Object -Skip 1 | Where-Object { $_.Trim() })) {
        if ($l -notmatch '^\s*>?\S+\s+(?:\S+\s+)?(\d+)\s+(\S+)\s+(\S+)') { return "unreadable quser line: $l" }
        $sessions++
        $state = $Matches[2]; $idle = $Matches[3]
        if ($state -match '^(Disc|Getr)') { continue }
        $min = if ($idle -match '^(none|kein\w*|\.)$') { 0 }
               elseif ($idle -match '^\d+$') { [int]$idle }
               elseif ($idle -match '^(\d+):(\d+)$') { [int]$Matches[1] * 60 + [int]$Matches[2] }
               elseif ($idle -match '^\d+\+\d+:\d+$') { 99999 }
               else { -1 }
        if ($min -lt 10) { return "user present ($state, idle $idle)" }
    }
    if ($sessions -eq 0) { return 'quser shows no session (or failed)' }
    return $null
}

# Only a plain ustar/GNU tar: bsdtar would also unpack gzip/xz/zstd, which allows a decompression bomb.
function Test-PlainTar([string]$path) {
    $b = New-Object byte[] 262
    $f = [IO.File]::OpenRead($path)
    try { $n = $f.Read($b, 0, 262) } finally { $f.Dispose() }
    return $n -eq 262 -and [Text.Encoding]::ASCII.GetString($b, 257, 5) -ceq 'ustar'
}

# Junctions and symlinks in the unpacked input could point Chrome or the cleanup outside the work dir.
function Test-HasReparse([string]$dir) {
    return [bool](Get-ChildItem $dir -Recurse -Force -Attributes ReparsePoint -ErrorAction SilentlyContinue | Select-Object -First 1)
}

# rd /s does not follow junctions or directory symlinks; PS 5.1 Remove-Item -Recurse does.
function Remove-Tree([string]$dir) {
    # try: under ErrorActionPreference Stop, PS 5.1 throws on any native stderr line, even with 2>$null.
    if (Test-Path $dir) { try { & "$env:WINDIR\System32\cmd.exe" /c rd /s /q "$dir" 2>$null | Out-Null } catch {} }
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

function Invoke-Gate {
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
    if (-not (Test-PlainTar "$dir\in.tar")) { Quit 2 'input is no plain (uncompressed) tar' }
    # bsdtar refuses absolute and .. member names unless -P is given.
    if (-not (Invoke-Tar @('-xf', "$dir\in.tar", '-C', $dir) $dir)) { Quit 2 'input is no valid tar' }
    if (Test-HasReparse $dir) { Quit 2 'input holds links or junctions' }
    Remove-Item "$dir\in.tar"
    $page = "$dir\in\page.html"
    if (-not (Test-Path $page -PathType Leaf)) { Quit 2 'input lacks in/page.html' }
    $size = (Get-ChildItem $dir -Recurse -File | Measure-Object Length -Sum).Sum
    if ($size -gt $MaxBytes) { Quit 2 'unpacked input over 50 MB' }

    $chrome = Find-Chrome
    if (-not $chrome) { Quit 4 'Chrome not installed' }
    $url = 'file:///' + ($page -replace '\\', '/') + '#' + $frag
    $flags = "--headless=new --use-angle=swiftshader --enable-unsafe-swiftshader --no-first-run --disable-extensions " +
             "--virtual-time-budget=8000 --user-data-dir=`"$dir\profile`" " +
             # Dead proxy for everything, loopback included: the page reaches neither LAN, localhost nor internet.
             "--proxy-server=`"http://127.0.0.1:9`" --proxy-bypass-list=`"<-loopback>`""
    if ($verb -eq 'shot') { $flags += " --screenshot=`"$dir\out\shot.png`" --window-size=$w,$h" } else { $flags += ' --dump-dom' }
    # start /low: Chrome and every child start at low priority. cmd is the tree root we kill on timeout.
    $p = Start-Process -FilePath "$env:WINDIR\System32\cmd.exe" -NoNewWindow -PassThru `
        -ArgumentList "/c start `"`" /low /b /wait `"$chrome`" $flags `"$url`"" `
        -RedirectStandardOutput "$dir\out\dom.html" -RedirectStandardError "$dir\chrome.err"
    if (-not $p.WaitForExit(120000)) {
        try { & "$env:WINDIR\System32\taskkill.exe" /PID $p.Id /T /F 2>$null | Out-Null } catch {}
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
    Remove-Tree $dir
}
exit $code
}

# Dot-sourced (tools/auslagern/test_gate.sh) only the functions load; run as a script the gate runs.
if ($MyInvocation.InvocationName -ne '.') { Invoke-Gate }
