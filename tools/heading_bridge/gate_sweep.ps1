param([string]$Filter = '*9-42*', [double]$K = 0.90, [double]$B = 1.0,
      [double]$WheelbaseM = 2.14, [int]$Win = 3, [double]$MinSpeed = 0.5,
      [double]$MaxWheelMove = 3.0, [switch]$GuidOnly)

# Replay of the planned MODEL-PLAUSIBILITY GATE on the raw frames, so the limits can be
# derived from the drives instead of being guessed.
#
# The bridge will compare the rate the RECEIVER reports against the rate the kinematics
# predict:
#     omega_meas  = chord of the raw attitude heading (col 6) over the window
#     omega_model = 57.3 * v * tan(k*delta + b) / L          (delta = col 11)
#     dev         = |omega_meas - omega_model|
# and DAMP (raise R) when dev exceeds      max(floorDegS, band * |omega_model|)
# - never discard, because a wrong k/b/L/slip must not be able to reject a real curve.
#
# What the limits have to do, judged on these logs:
#   * fire on frames whose heading is NOT RTK fixed (col 8 != 4) - that is the
#     reception trouble the operator reports, and the heading quality is the only
#     honest label the log carries,
#   * stay quiet on RTK-fixed frames - the last drives are described as "much better",
#     and a gate that fires there only adds lag.
# The sweep prints the false-alarm rate (fires on good frames) against the detection
# rate (fires on bad frames) for a grid of band and floor, plus the deviation
# percentiles that say which band is even possible.
# Columns: 1 t, 4 v, 6 att_hdg, 8 headingQuality, 9 sats, 10 fixQuality, 11 wheel,
#          12 psi, 16 state, 52 guid
function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

$f = (Get-ChildItem -Path . -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'no log found'; exit 1 }
$t = [System.IO.File]::ReadAllText($f)
$L = $t -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$tm = New-Object System.Collections.Generic.List[double]
$sp = New-Object System.Collections.Generic.List[double]
$at = New-Object System.Collections.Generic.List[double]
$wh = New-Object System.Collections.Generic.List[double]
$hq = New-Object System.Collections.Generic.List[int]
$fx = New-Object System.Collections.Generic.List[int]
$st = New-Object System.Collections.Generic.List[string]
$gd = New-Object System.Collections.Generic.List[int]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 17) { continue }
    $tm.Add([double]$g[1]); $sp.Add([double]$g[4]); $at.Add([double]$g[6])
    $wh.Add([double]$g[11]); $hq.Add([int]$g[8]); $fx.Add([int]$g[10])
    $st.Add($g[16]); $gd.Add($(if ($g.Count -ge 53) { [int]$g[52] } else { -1 }))
}
$n = $tm.Count
if ($n -lt 200) { 'too few frames'; exit 1 }

$dev = New-Object System.Collections.Generic.List[double]
$mo = New-Object System.Collections.Generic.List[double]
$bad = New-Object System.Collections.Generic.List[bool]
$fxBad = New-Object System.Collections.Generic.List[bool]
$rad0 = [math]::PI / 180.0
for ($i = $Win; $i -lt $n; $i++) {
    if ($st[$i] -ne 'LIVE' -or $st[$i - $Win] -ne 'LIVE') { continue }
    if ($sp[$i] -lt $MinSpeed) { continue }
    if ($GuidOnly -and $gd[$i] -ne 1) { continue }
    # accumulate the model's heading change and the derivative column over the window,
    # exactly as the firmware estimator does (one step per frame, dt per step)
    $X = 0.0; $Q = 0.0; $ok = $true; $sawBad = $false; $sawFixes = $true
    for ($j = ($i - $Win + 1); $j -le $i; $j++) {
        $dtj = ($tm[$j] - $tm[$j - 1]) / 1000.0
        if ($dtj -le 0.05 -or $dtj -gt 0.5) { $ok = $false; break }
        if ($hq[$j] -ne 4) { $sawBad = $true }
        if ($fx[$j] -lt 4) { $sawFixes = $false }
        $d = $wh[$j]
        if ([math]::Abs($d) -gt 45.0) { $ok = $false; break }
        $cs = [math]::Cos($d * $rad0)
        if ([math]::Abs($cs) -lt 0.2) { $ok = $false; break }
        $X += 57.29577951308232 * $sp[$j] * [math]::Tan($d * $rad0) / $WheelbaseM * $dtj
        $Q += 57.29577951308232 * $sp[$j] / ($cs * $cs) / $WheelbaseM * $dtj
    }
    if (-not $ok) { continue }
    $M = $K * $X + $Q * ($B * $rad0)                    # model heading change [deg]
    $meas = Wrap180 ($at[$i] - $at[$i - $Win])          # measured heading change [deg]
    $dev.Add([math]::Abs($meas - $M)); $mo.Add([math]::Abs($M))
    $bad.Add($sawBad)
    $fxBad.Add(-not $sawFixes)
}
$m = $dev.Count
if ($m -lt 50) { Write-Host ('only {0} usable frames' -f $m); exit 0 }
$idxGood = New-Object System.Collections.Generic.List[int]
$idxBad  = New-Object System.Collections.Generic.List[int]
foreach ($i in 0..($m - 1)) { if ($bad[$i]) { $idxBad.Add($i) } else { $idxGood.Add($i) } }
$devGood = $idxGood | ForEach-Object { $dev[$_] }
$devBad  = $idxBad  | ForEach-Object { $dev[$_] }
$turn = New-Object System.Collections.Generic.List[double]
$straight = New-Object System.Collections.Generic.List[double]
$idxTurn = New-Object System.Collections.Generic.List[int]
$idxStraight = New-Object System.Collections.Generic.List[int]
foreach ($i in 0..($m - 1)) {
    if ($mo[$i] -ge 3.0) { $turn.Add($dev[$i]); $idxTurn.Add($i) }
    else { $straight.Add($dev[$i]); $idxStraight.Add($i) }
}
$nFxb = 0; foreach ($b in $fxBad) { if ($b) { $nFxb++ } }
$sel = ''
if ($GuidOnly) { $sel = ' (guidance only)' }
Write-Host ('== ' + (Split-Path $f -Leaf))
Write-Host ('   k={0:N3} b={1:N1} deg  L={2:N2} m  WINDOW {3:N1} s  windows used {4}{5}' -f `
    $K, $B, $WheelbaseM, ($Win * 0.1), $m, $sel)
Write-Host ('   window with a heading that is not RTK fixed: {0} of {1} ({2:N1} %)   with a position not RTK fixed: {3} ({4:N1} %)' -f `
    $idxBad.Count, $m, (100.0 * $idxBad.Count / $m), $nFxb, (100.0 * $nFxb / $m))
Write-Host ('   |model heading change| per window: p10 {0:N2} p50 {1:N2} p90 {2:N2} deg' -f `
    (Pct $mo 0.1), (Pct $mo 0.5), (Pct $mo 0.9))
Write-Host ('   dev (deg per window), RTK-fixed : p50 {0:N2} p90 {1:N2} p99 {2:N2}   | turning(>=3 deg) p50 {3:N2} p90 {4:N2}' -f `
    (Pct $devGood 0.5), (Pct $devGood 0.9), (Pct $devGood 0.99), (Pct $turn 0.5), (Pct $turn 0.9))
if ($devBad.Count -gt 5) {
    Write-Host ('   dev (deg per window), NOT RTK  : p50 {0:N2} p90 {1:N2} p99 {2:N2}' -f `
        (Pct $devBad 0.5), (Pct $devBad 0.9), (Pct $devBad 0.99))
} else {
    Write-Host ('   dev (deg per window), NOT RTK  : - (only {0} windows)' -f $devBad.Count)
}
Write-Host ''
Write-Host '   floorDeg  band | fire on good (FA %) | fire on bad (DET %)'
foreach ($fl in @(1.5, 2.0, 3.0, 4.0, 6.0)) {
    foreach ($band in @(0.20, 0.30, 0.40, 0.60)) {
        $fa = 0; $det = 0
        for ($i = 0; $i -lt $m; $i++) {
            $lim = [math]::Max($fl, $band * $mo[$i])
            if ($dev[$i] -gt $lim) { if ($bad[$i]) { $det++ } else { $fa++ } }
        }
        $faPct = 0.0; if ($idxGood.Count -gt 0) { $faPct = 100.0 * $fa / $idxGood.Count }
        $detPct = 0.0; if ($idxBad.Count -gt 0) { $detPct = 100.0 * $det / $idxBad.Count }
        Write-Host ('   {0,6:N1}  {1,4:N2}  | {2,10:N1}        | {3,10:N1}' -f $fl, $band, $faPct, $detPct)
    }
}
Write-Host '   (FA = fires although every heading in the window was RTK fixed -> costs a little'
Write-Host '    lag only; DET = catches a window in which the heading quality had dropped.)'
