# bnet state classifier: decides whether this PC may take lab work right now.
# Pure function so it can be tested without Windows; the agent feeds it one sample every 5 s.
# History is newest first; the newest entry that carries a .Result is the previous decision.

$IdleAfterSec   = 600   # 10 min without mouse/keyboard
$WindowSec      = 180   # load window for light/heavy
$LoadLimitPct   = 50    # any sample at or above this in CPU or GPU = heavy
$SettleSec      = 60    # state must hold this long before a job may (re)start
$ActiveWindowSec = 60   # idle ends only on sustained input: input in this many 5-s ticks within this window
$ActiveTicks    = 3
$WatchingSec    = 120   # a display request counts only with input this recent (someone is watching)

function Get-BnetState {
    param(
        [Parameter(Mandatory, Position = 0)][hashtable]$Sample,
        [Parameter(Position = 1)][object[]]$History = @(),
        [Parameter(Position = 2)][datetime]$Now = (Get-Date)
    )

    $prev = @($History | Where-Object { $_ -and $_.Result }) | Select-Object -First 1
    # Locked screen or nobody logged on: nobody uses the PC, so media/fullscreen/input do not count; load still does.
    $nobody = -not $Sample.SessionActive -or $Sample.Locked
    # Audio alone (a background YouTube tab) never blocks; we only decide for our job, never touch the user's apps.
    $watching = $Sample.Fullscreen -or ($Sample.DisplayRequired -and $Sample.InputIdleSec -lt $WatchingSec)
    $state =
        & {
            # Load is checked first: a fullscreen game is not a film, and a gamepad game has no mouse/keyboard input.
            $window = @($History | Where-Object { $_ -and ($Now - $_.Time).TotalSeconds -le $WindowSec }) + $Sample
            $peak = ($window | ForEach-Object { [math]::Max([double]$_.CpuPct, [double]$_.GpuPct) } | Measure-Object -Maximum).Maximum
            # A mouse bump touches one or two ticks; someone working at the PC touches most of them.
            $ticks = @(@($History | Where-Object { $_ -and ($Now - $_.Time).TotalSeconds -le $ActiveWindowSec }) + $Sample |
                Where-Object { $_.SessionActive -and -not $_.Locked -and $_.InputIdleSec -le 5 }).Count
            if ($peak -ge $LoadLimitPct) { 'heavy' }
            elseif (-not $nobody -and $watching) { 'media' }
            elseif ($nobody -or $Sample.InputIdleSec -ge $IdleAfterSec) { 'idle' }
            elseif ($prev -and $prev.Result.State -eq 'idle' -and $ticks -lt $ActiveTicks) { 'idle' }
            else { 'light' }
        }

    # idle, light and media (a film, owner 2026-12-31) allow work, so moving between them keeps the settle clock running.
    $usable = 'idle', 'light', 'media'
    $since = $Now
    if ($prev) {
        $p = $prev.Result
        if ($p.State -eq $state -or ($p.State -in $usable -and $state -in $usable)) { $since = $p.Since }
    }

    [pscustomobject]@{
        State      = $state
        JobAllowed = ($state -in $usable) -and (($Now - $since).TotalSeconds -ge $SettleSec)
        Since      = $since
    }
}

Export-ModuleMember -Function Get-BnetState
