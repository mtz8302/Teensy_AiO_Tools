param([string]$Log, [double]$L = 2.14, [double]$Offset = 90.0, [double]$MinV = 1.0,
      [double]$TauMaxS = 1.0, [double]$TauMinS = 0.05, [double]$OmegaFull = 15.0,
      [double]$WheelCorr = 0.906, [double]$PersistS = 0.4)
# ============================================================================
# CLEAN comparison. Metrics that AOG cares about, robust against phase bleeding
# (the antenna lever arm adds (a/v)*d(omega)/dt during turn transients, which
#  contaminated the earlier bucket split):
#   1) TWITCH  : frames per 1000 where |d(est)| > 1.5 deg in ONE 100 ms step while
#                the path is straight (|pathRate| < 3 deg/s)  <- the operator's noise
#   2) FOLLOW  : in sustained turns (|pathRate| >= 10 deg/s, >= 0.5 s in), the median
#                of |d(est)| / |pathRate|  -> 1.0 = keeps up, < 1 = lags
#   3) SETTLE  : frames per 1000 where the path turns but the estimate does not
#                (|pathRate| >= 10 and |d(est)| < 2 deg/s) -> "swallowed the turn"
# Variants: base (logged psi), avgFixed, oper (tau ramp by wheel), phys (physical
# bound from v AND wheel), physP (+persistence), gate (firmware style). MarginRate
# is swept for the physical variant because it dominates its behaviour.
# ============================================================================
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$LNS = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $LNS) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; att = [double]$g[6]; wheel = [double]$g[11]
            psi = [double]$g[12]; wq = [double]$g[57]; path = [double]::NaN
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
function Med($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
function F($x) { if ([double]::IsNaN($x)) { return '   n/a' }; return ('{0,8:N2}' -f $x) }
$RAD = 0.017453292519943295
$DEG = 57.29577951308232
$dLat = 111320.0
for ($i = 0; $i -lt $ROWS.Count; $i++) {
    $m3 = [math]::Min(3, [math]::Min($i, $ROWS.Count - 1 - $i))
    if ($m3 -lt 3) { continue }
    $mn = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
    # instantaneous path direction from a SHORT chord (0.3 s) for the twitch test
    $dx = ($ROWS[$i + $m3].lon - $ROWS[$i - $m3].lon) * $mn
    $dy = ($ROWS[$i + $m3].lat - $ROWS[$i - $m3].lat) * $dLat
    if ([math]::Sqrt($dx * $dx + $dy * $dy) -lt 0.1) { continue }
    $d1 = [math]::Atan2($dx, $dy) * $DEG
    # and a longer pair of chords (+-0.5 s before vs after) for the turn rate
    $m5 = 5
    $dxB = ($ROWS[$i].lon - $ROWS[$i - $m5].lon) * $mn; $dyB = ($ROWS[$i].lat - $ROWS[$i - $m5].lat) * $dLat
    $dxA = ($ROWS[$i + $m5].lon - $ROWS[$i].lon) * $mn; $dyA = ($ROWS[$i + $m5].lat - $ROWS[$i].lat) * $dLat
    if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -lt 0.25 -or [math]::Sqrt($dxA * $dxA + $dyA * $dyA) -lt 0.25) { continue }
    $dtW = $ROWS[$i + $m5].t - $ROWS[$i - $m5].t
    if ($dtW -lt 0.5) { continue }
    $ROWS[$i].path = (W (([math]::Atan2($dxA, $dyA) - [math]::Atan2($dxB, $dyB)) * $DEG)) / $dtW
}
# the path turn is "sustained" when BOTH the short chord and the long rate agree
$res = @{}
$mkVariant = {
    param($nm, $estFn)
}
function RunVariant([string]$nm, [scriptblock]$stepFn) {
    $est = $ROWS[0].psi; $prev = $est
    $twitch = 0; $nStraight = 0; $nTurn = 0; $swallow = 0
    $follow = New-Object System.Collections.Generic.List[double]
    $dev = New-Object System.Collections.Generic.List[double]
    $st = @{ est = $est; lockUntil = -1.0; devSince = -1.0; prev = $prev }
    for ($i = 1; $i -lt $ROWS.Count; $i++) {
        $rw = $ROWS[$i]
        $dt = $rw.t - $ROWS[$i - 1].t
        if ($dt -le 0.02 -or $dt -gt 0.4) { $dt = 0.1 }
        $meas = W ($rw.att + $Offset)
        & $stepFn $st $rw $meas $dt
        $st.est = $st.est
        if ($rw.v -lt $MinV -or [double]::IsNaN($rw.path)) { $st.prev = $st.est; continue }
        $d = (W ($st.est - $st.prev)) / $dt
        $st.prev = $st.est
        $pr = $rw.path
        if ([math]::Abs($pr) -lt 3.0) {
            $nStraight++
            if ([math]::Abs($d) -gt 15.0) { $twitch++ }        # > 1.5 deg per 100 ms
        }
        if ([math]::Abs($pr) -ge 10.0) {
            $nTurn++
            $follow.Add([math]::Abs($d) / [math]::Abs($pr))
            if ([math]::Abs($d) -lt 2.0) { $swallow++ }
            $dev.Add([math]::Abs($d - $pr))
        }
    }
    $res[$nm] = [pscustomobject]@{
        twitch = (1000.0 * $twitch / [math]::Max(1, $nStraight))
        follow = (Med $follow); nTurn = $nTurn
        swallow = (1000.0 * $swallow / [math]::Max(1, $nTurn))
        dev = (Med $dev)
    }
}
RunVariant 'base' { param($s, $rw, $m, $dt) $s.est = $rw.psi }
RunVariant 'avgFixed' { param($s, $rw, $m, $dt) $s.est = W ($s.est + [math]::Min(1.0, $dt / $TauMaxS) * (W ($m - $s.est))) }
RunVariant 'oper' {
    param($s, $rw, $m, $dt)
    $ow = [math]::Abs($DEG * $rw.v * [math]::Tan($rw.wheel * $WheelCorr * $RAD) / $L)
    $wg = [math]::Min(1.0, $ow / $OmegaFull); if ($rw.wq -lt 30.0) { $wg = 0.5 }
    $s.est = W ($s.est + [math]::Min(1.0, $dt / ($TauMaxS + ($TauMinS - $TauMaxS) * $wg)) * (W ($m - $s.est)))
}
foreach ($mg in @(2.0, 5.0)) {
    RunVariant ("phys$mg")([scriptblock]::Create(@"
param(`$s, `$rw, `$m, `$dt)
`$allowed = $DEG * `$rw.v * [math]::Tan(([math]::Abs(`$rw.wheel) * $WheelCorr + 2.0) * $RAD) / $L + $mg
`$rate = [math]::Abs((W (`$m - `$s.est)) / `$dt)
`$exc = [math]::Max(0.0, `$rate - `$allowed)
`$w = `$allowed / (`$allowed + `$exc)
`$s.est = W (`$s.est + [math]::Min(1.0, `$w) * (W (`$m - `$s.est)))
"@))
}
# ---- RATE LIMITER (the operator's idea as a slew limit, not an average) --------
foreach ($mg in @(2.0, 5.0)) {
    RunVariant ("lim$mg")([scriptblock]::Create(@"
param(`$s, `$rw, `$m, `$dt)
`$allowed = ($DEG * `$rw.v * [math]::Tan(([math]::Abs(`$rw.wheel) * $WheelCorr + 2.0) * $RAD) / $L + $mg) * `$dt
`$diff = W (`$m - `$s.est)
if (`$diff -gt `$allowed) { `$diff = `$allowed } elseif (`$diff -lt -`$allowed) { `$diff = -`$allowed }
`$s.est = W (`$s.est + `$diff)
"@))
}
# ---- rate limiter WITH persistence (a lasting deviation means the bound was too tight)
foreach ($mg in @(2.0)) {
    RunVariant ("limP$mg")([scriptblock]::Create(@"
param(`$s, `$rw, `$m, `$dt)
`$allowed = ($DEG * `$rw.v * [math]::Tan(([math]::Abs(`$rw.wheel) * $WheelCorr + 2.0) * $RAD) / $L + $mg) * `$dt
`$diff = W (`$m - `$s.est)
`$over = [math]::Abs(`$diff) - `$allowed
if (`$over -gt 0.0) {
    if (`$s.devSince -lt 0.0) { `$s.devSince = `$rw.t } elseif ((`$rw.t - `$s.devSince) -gt $PersistS) { `$allowed = `$allowed * 3.0 }
} else { `$s.devSince = -1.0 }
if (`$diff -gt `$allowed) { `$diff = `$allowed } elseif (`$diff -lt -`$allowed) { `$diff = -`$allowed }
`$s.est = W (`$s.est + `$diff)
"@))
}
RunVariant 'gate' {
    param($s, $rw, $m, $dt)
    $ow = [math]::Abs($DEG * $rw.v * [math]::Tan($rw.wheel * $WheelCorr * $RAD) / $L)
    $resid = W ($m - $s.est)
    if ($rw.t -gt $s.lockUntil) {
        $lim = [math]::Max(3.0, 0.30 * [math]::Abs($ow * 0.3))
        if ([math]::Abs($resid) -gt $lim) { $s.lockUntil = $rw.t + 0.3; $a = 0.02 } else { $a = [math]::Min(1.0, $dt / 0.2) }
    } else { $a = 0.02 }
    $s.est = W ($s.est + $a * $resid)
}
# ---- rate limiter, but the accepted PATH turn raises the bound (turn entry!) ----
foreach ($mg in @(2.0)) {
    RunVariant ("limW$mg")([scriptblock]::Create(@"
param(`$s, `$rw, `$m, `$dt)
`$bW = $DEG * `$rw.v * [math]::Tan(([math]::Abs(`$rw.wheel) * $WheelCorr + 2.0) * $RAD) / $L + $mg
`$bP = 0.0
if (-not [double]::IsNaN(`$rw.path)) { `$bP = [math]::Abs(`$rw.path) * 1.25 + $mg }
`$allowed = `$bW
if (`$bP -gt `$allowed) { `$allowed = `$bP }
`$allowed = `$allowed * `$dt
`$diff = W (`$m - `$s.est)
if (`$diff -gt `$allowed) { `$diff = `$allowed } elseif (`$diff -lt -`$allowed) { `$diff = -`$allowed }
`$s.est = W (`$s.est + `$diff)
"@))
}
Write-Host ("===== {0}   (v >= {1} m/s)" -f (Split-Path $Log -Leaf), $MinV)
Write-Host ("{0,-10} {1,14} {2,12} {3,12} {4,12}" -f 'variant', 'TWITCH/1000', 'FOLLOW', 'SWALLOW/1000', '|d-pr| p50')
foreach ($nm in @('base', 'avgFixed', 'oper', 'phys2', 'lim2', 'limP2', 'limW2', 'gate')) {
    if (-not $res.ContainsKey($nm)) { continue }
    $r = $res[$nm]
    Write-Host ("{0,-10} {1,14} {2,12} {3,12} {4,12}" -f `
        $nm, ('{0,7:N2}' -f $r.twitch), (F $r.follow), ('{0,7:N2}' -f $r.swallow), (F $r.dev))
}
Write-Host "  TWITCH  = per 1000 straight frames: a >1.5 deg step in 100 ms  (lower = better, this IS the operator's complaint)"
Write-Host "  FOLLOW  = median |d(est)|/|path| in real turns (1.0 = keeps up)"
Write-Host "  SWALLOW = per 1000 turn frames with the estimate standing still (must stay ~0)"
Write-Host "  |d-pr|  = median rate error in turns, deg/s"