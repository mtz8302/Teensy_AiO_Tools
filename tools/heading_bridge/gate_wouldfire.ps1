param([string]$Log, [double]$L = 2.14, [double]$Offset = 90.0, [double]$WheelCorr = 0.906,
      [double]$FloorDeg = 3.0, [double]$BandPct = 0.30, [double]$WinS = 0.3)
# ============================================================================
# Would a CORRECT cpd / max steer angle make the model gate grip and damp the
# heading noise under the trees?  The gate criterion is copied from the firmware
#   fire  when  |measChange - modelChange| > max(gateFloorDeg, gateBandPct*|M|)
# with M = steerScale*X + Q*bias, X = sum 57.3*v*tan(delta)/L*dt.
# Simulated on the log at 10 Hz (3 samples = 300 ms), for three variants:
#   A  as logged                (cpd 18.12 in force)
#   B  cpd corrected            (wheel angle 9.4 % smaller -> WheelCorr)
#   C  fully scaled             (B plus the remaining scale from the circle fit)
# and split by phase: "trees noise" (the path does NOT turn, the receiver moves)
# vs "real turn" (the path turns).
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
            v = [double]$g[4]; att = [double]$g[6]; hdQ = [int]$g[8]
            wheel = [double]$g[11]; scb = [double]$g[53]; wq = [double]$g[57]
            pathRate = [double]::NaN
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
function Med($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
function F($x) { if ([double]::IsNaN($x)) { return '  n/a' }; return ('{0,7:N2}' -f $x) }
$dLat = 111320.0
for ($i = 5; $i + 5 -lt $ROWS.Count; $i++) {
    $mn = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
    $dxB = ($ROWS[$i].lon - $ROWS[$i - 5].lon) * $mn; $dyB = ($ROWS[$i].lat - $ROWS[$i - 5].lat) * $dLat
    $dxA = ($ROWS[$i + 5].lon - $ROWS[$i].lon) * $mn; $dyA = ($ROWS[$i + 5].lat - $ROWS[$i].lat) * $dLat
    if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -lt 0.25 -or [math]::Sqrt($dxA * $dxA + $dyA * $dyA) -lt 0.25) { continue }
    $dirB = [math]::Atan2($dxB, $dyB) * 180.0 / [math]::PI
    $dirA = [math]::Atan2($dxA, $dyA) * 180.0 / [math]::PI
    $dtW = $ROWS[$i + 5].t - $ROWS[$i - 5].t
    if ($dtW -gt 0.5) { $ROWS[$i].pathRate = (W ($dirA - $dirB)) / $dtW }
}
# the gate window: 3 log samples = 300 ms, evaluated on every frame (sliding)
function ModelChange($i, [double]$wScale, [double]$biasDeg) {
    $X = 0.0; $Q = 0.0
    for ($k = $i; $k -lt ($i + 3); $k++) {
        $dt = $ROWS[$k + 1].t - $ROWS[$k].t
        if ($dt -le 0.02 -or $dt -gt 0.4) { continue }
        $v = 0.5 * ($ROWS[$k].v + $ROWS[$k + 1].v)
        $dRad = ($ROWS[$k].wheel * $wScale) * 0.017453292519943295
        $X += 57.29577951308232 * $v * [math]::Tan($dRad) / $L * $dt
        $cs = [math]::Cos($dRad); $sec2 = if (($cs * $cs) -gt 0.04) { 1.0 / ($cs * $cs) } else { 25.0 }
        $Q += 57.29577951308232 * $v * $sec2 / $L * $dt
    }
    return @($X, $Q)
}
$variants = @(
    @{ name = 'A as logged (cpd 18.1)'; ws = 1.0; bias = 'log'; fire = 0; n = 0; fireTurn = 0; nTurn = 0; devs = (New-Object System.Collections.Generic.List[double]) },
    @{ name = 'B cpd corrected (x0.91)'; ws = $WheelCorr; bias = 'log'; fire = 0; n = 0; fireTurn = 0; nTurn = 0; devs = (New-Object System.Collections.Generic.List[double]) },
    @{ name = 'C B + scale 0.92     '; ws = ($WheelCorr * 0.92); bias = 'log'; fire = 0; n = 0; fireTurn = 0; nTurn = 0; devs = (New-Object System.Collections.Generic.List[double]) }
)
for ($i = 5; $i + 5 -lt $ROWS.Count; $i++) {
    if ($ROWS[$i].v -lt 1.0) { continue }
    if ([double]::IsNaN($ROWS[$i].pathRate)) { continue }
    $measChange = W ($ROWS[$i + 3].att - $ROWS[$i].att)
    $isNoise = ([math]::Abs($measChange) -gt 1.0) -and ([math]::Abs($ROWS[$i].pathRate) -lt 5.0)
    $isTurn = ([math]::Abs($ROWS[$i].pathRate) -gt 10.0)
    if (-not ($isNoise -or $isTurn)) { continue }
    foreach ($vr in $variants) {
        $mq = ModelChange $i $vr.ws 0.0
        $M = $mq[0] + $mq[1] * ($ROWS[$i].scb * 0.017453292519943295)
        $dev = [math]::Abs($measChange - $M)
        $lim = [math]::Max($FloorDeg, $BandPct * [math]::Abs($M))
        $fire = ($dev -gt $lim)
        if ($isNoise) {
            $vr.n++
            if ($fire) { $vr.fire++ }
            $vr.devs.Add($dev)
        }
        if ($isTurn) {
            $vr.nTurn++
            if ($fire) { $vr.fireTurn++ }
        }
    }
}
Write-Host ("===== {0}   gate window {1}s, floor {2} deg, band {3}" -f (Split-Path $Log -Leaf), $WinS, $FloorDeg, $BandPct)
Write-Host ("{0,-26} {1,7} {2,9} {3,8} {4,9} {5,8} {6,9}" -f `
    'variant', 'n_noise', 'FIRE noise', ' (rate)', 'n_turn', 'FIRE turn', '(rate)')
foreach ($vr in $variants) {
    Write-Host ("{0,-26} {1,7} {2,9} {3,8:N1} {4,9} {5,8} {6,9:N1}" -f `
        $vr.name, $vr.n, $vr.fire, (100.0 * $vr.fire / [math]::Max(1, $vr.n)), `
        $vr.nTurn, $vr.fireTurn, (100.0 * $vr.fireTurn / [math]::Max(1, $vr.nTurn)))
}
Write-Host ""
Write-Host "  dev (the gate's disagreement, deg) in the NOISE windows:"
foreach ($vr in $variants) {
    $dd = $vr.devs
    Write-Host ("    {0,-26} p50 {1} p90 {2}   (the limit is ~{3:N1} deg on a straight line)" -f `
        $vr.name, (F (Med $dd)), (F (@($dd | Sort-Object)[[int](0.9 * $dd.Count)])), $FloorDeg)
}