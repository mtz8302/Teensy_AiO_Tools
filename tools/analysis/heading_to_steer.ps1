param(
    [string]$Filter = '2026-10-02 16-30*',
    [double]$AzNoiseDeg = 1.0,
    [double]$WheelQuietDeg = 0.15,
    [double]$LongWin = 1.0,
    [double]$MinV = 0.8,
    [string]$Noise = 'n05'
)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# Does heading noise of 1...2 deg produce STEERING MOVEMENTS?
#
# Chain (all in the log): az_out (what AgOpenGPS gets, 10 Hz) -> AgOpenGPS' own
# pivot/heading error -> aog_tgt_deg (the commanded steering angle) -> pwm.
# The operator's observation: 1...2 deg of heading noise over ~1 s makes the steering move.
#
# The operator's own caveat is respected: the PWM is FILTERED by the steering controller, so
# the PWM is only the RESPONSE, never the cause. The cause is measured upstream on az_out,
# and the amplification az -> tgt -> pwm is reported, so the required az_out noise can be
# computed instead of guessed.
#
# Noise measures (az_out minus a local reference; a steady rotation is NOT noise):
#   n05 = az_out - median(5 frames)   = fast jitter, ~0.5 s
#   n1s = az_out - mean(+-LongWin s)  = the "1...2 deg over one second" band described
# "Wheel quiet" = the wheel angle itself did not move, so any steering movement is NOT a
# reaction to a real steering command.
#
#   .\heading_to_steer.ps1 -Filter '2026-10-02 16-30*'
# ---------------------------------------------------------------------------------
$f = Get-ChildItem -File -Filter "$Filter.txt" | Select-Object -First 1
if ($null -eq $f) { Write-Host "no log matches '$Filter.txt'"; return }
$d = Read-HrLog $f.FullName
$n = $d.n
if ($null -eq $d.aog_tgt_deg) { Write-Host 'log has no aog_tgt_deg/pwm columns'; return }

$half = [int][math]::Max(2, [math]::Round($LongWin * 5))
function MedN($v, $k, $h) {
    $s = @(); for ($q = $k - $h; $q -le $k + $h; $q++) { if ($q -ge 0 -and $q -lt $n) { $s += $v[$q] } }
    $s = @($s | Sort-Object); return $s[[int][math]::Floor($s.Count / 2)]
}
function MeanN($v, $k, $h) {
    $s = 0.0; $c = 0; for ($q = $k - $h; $q -le $k + $h; $q++) { if ($q -ge 0 -and $q -lt $n) { $s += $v[$q]; $c++ } }
    return ($s / [math]::Max(1, $c))
}
$az = $d.az_out; $tg = $d.aog_tgt_deg; $pw = $d.pwm; $wh = $d.wheel_deg
$n05 = New-Object double[] $n; $n1s = New-Object double[] $n
$t05 = New-Object double[] $n; $p05 = New-Object double[] $n
$t1s = New-Object double[] $n; $p1s = New-Object double[] $n
for ($k = 1; $k -lt $n - 1; $k++) {
    $n05[$k] = (Wrap180 ($az[$k] - (MedN $az $k 2)))
    $n1s[$k] = (Wrap180 ($az[$k] - (MeanN $az $k $half)))
    $t05[$k] = (Wrap180 ($tg[$k] - (MedN $tg $k 2)))
    $p05[$k] = $pw[$k] - (MeanN $pw $k $half)
    $t1s[$k] = (Wrap180 ($tg[$k] - (MeanN $tg $k $half)))
    $p1s[$k] = $pw[$k] - (MeanN $pw $k 10)
}
$guid = @($d.guid | Where-Object { $_ -eq 1 }).Count
"== {0}   frames {1}   guidance on {2:N0} %" -f $f.Name, $n, (100.0 * $guid / $n)
$idx = 0..($n - 1) | Where-Object { $_ -ge $half -and $_ -lt ($n - $half) }
$a05 = @($idx | ForEach-Object { [math]::Abs($n05[$_]) })
$a1s = @($idx | ForEach-Object { [math]::Abs($n1s[$_]) })
$atg = @($idx | ForEach-Object { [math]::Abs($t05[$_]) })
$apw = @($idx | ForEach-Object { [math]::Abs($p05[$_]) })
foreach ($pair in @(@('az_out noise n05', $a05), @('az_out noise n1s', $a1s), @('aog_tgt noise', $atg), @('pwm noise (filtered)', $apw))) {
    '{0,-22} p50 {1,6:N3}  p90 {2,6:N3}  p99 {3,6:N3}  max {4,6:N3}' -f $pair[0], (Pct $pair[1] 0.5), (Pct $pair[1] 0.9), (Pct $pair[1] 0.99), (($pair[1] | Measure-Object -Maximum).Maximum)
}

function Fit($x, $y) {
    $sx = 0.0; $sy = 0.0; $sxy = 0.0; $sxx = 0.0; $syy = 0.0; $c = 0
    for ($i = 0; $i -lt $x.Count; $i++) {
        $sx += $x[$i]; $sy += $y[$i]; $sxy += $x[$i] * $y[$i]; $sxx += $x[$i] * $x[$i]; $syy += $y[$i] * $y[$i]; $c++
    }
    $num = $c * $sxy - $sx * $sy; $den = $c * $sxx - $sx * $sx
    $slope = if ($den -ne 0) { $num / $den } else { [double]::NaN }
    $corr = if ($den -ne 0 -and ($c * $syy - $sy * $sy) -ne 0) { $num / [math]::Sqrt($den * ($c * $syy - $sy * $sy)) } else { [double]::NaN }
    [pscustomobject]@{ n = $c; slope = $slope; corr = $corr }
}
$gx = @(); $gy = @(); for ($k = 1; $k -lt $n - 1; $k++) { $gx += $n05[$k]; $gy += $t05[$k] }
$f1 = Fit $gx $gy
$gx2 = @(); $gy2 = @(); for ($k = 1; $k -lt $n - 1; $k++) { $gx2 += $t05[$k]; $gy2 += $p05[$k] }
$f2 = Fit $gx2 $gy2
''
'AMPLIFICATION (least squares on the jitter components, no lag search):'
'   0.5 s band: az_out -> aog_tgt  slope {0,6:N2} deg/deg  corr {1,6:N2}   |  aog_tgt -> pwm  slope {2,7:N2} corr {3,6:N2}' -f $f1.slope, $f1.corr, $f2.slope, $f2.corr
$h1 = @(); $g1 = @(); for ($k = 1; $k -lt $n - 1; $k++) { $h1 += $n1s[$k]; $g1 += $t1s[$k] }
$f3 = Fit $h1 $g1
$h2 = @(); $g2 = @(); for ($k = 1; $k -lt $n - 1; $k++) { $h2 += $t1s[$k]; $g2 += $p1s[$k] }
$f4 = Fit $h2 $g2
'   1.0 s band: az_out -> aog_tgt  slope {0,6:N2} deg/deg  corr {1,6:N2}   |  aog_tgt -> pwm  slope {2,7:N2} corr {3,6:N2}' -f $f3.slope, $f3.corr, $f4.slope, $f4.corr
'   ranges: aog_tgt {0:N1} ... {1:N1} deg | pwm {2} ... {3} | wheel {4:N1} ... {5:N1} deg' -f `
    ($tg | Measure-Object -Minimum).Minimum, ($tg | Measure-Object -Maximum).Maximum, `
    ($pw | Measure-Object -Minimum).Minimum, ($pw | Measure-Object -Maximum).Maximum, `
    ($wh | Measure-Object -Minimum).Minimum, ($wh | Measure-Object -Maximum).Maximum
'   frames guid on / v>{0:N1} m/s / wheel quiet / noise>{1:N1} deg  (the four conditions, step by step):' -f $MinV, $AzNoiseDeg
$c1 = @(); $c2 = @(); $c3 = @()
for ($k = 2; $k -lt $n - 1; $k++) {
    if ($d.guid[$k] -ne 1) { continue }
    $c1 += $k
    if ($d.v_mps[$k] -ge $MinV) { $c2 += $k }
    if (($d.v_mps[$k] -ge $MinV) -and ([math]::Abs((Wrap180 ($wh[$k] - $wh[$k - 1]))) -le $WheelQuietDeg)) { $c3 += $k }
}
$left = 0
for ($i = 0; $i -lt $c3.Count; $i++) { if ([math]::Abs($nz[$c3[$i]]) -ge $AzNoiseDeg) { $left++ } }
'      {0,5}  {1,5}  {2,5}  -> noise filter left {3}' -f $c1.Count, $c2.Count, $c3.Count, $left
''
'A slope near 1 in the first line means the heading noise passes 1:1 into the steering angle.'
'A small correlation in the second line means the controller filters most of it - but movement is'
'what the controller cannot remove, and movement is what the operator feels.'

$ep = New-Object System.Collections.Generic.List[int]
# Which band counts as "noise": n05 = the fast jitter (median of 5 frames, ~0.5 s) or
# n1s = the operator's band (deviation from the local mean over LongWin seconds). A steady
# rotation is inside the mean, so the curvature itself is not mistaken for noise.
$nz = if ($Noise -eq 'n1s') { $n1s } else { $n05 }
for ($k = 2; $k -lt $n - 1; $k++) {
    if ($d.guid[$k] -ne 1) { continue }
    if ($d.v_mps[$k] -lt $MinV) { continue }
    if ([math]::Abs((Wrap180 ($wh[$k] - $wh[$k - 1]))) -gt $WheelQuietDeg) { continue }
    if ([math]::Abs($nz[$k]) -lt $AzNoiseDeg) { continue }
    $ep.Add($k)
}
$runs = 0; $cur = 0; $maxRun = 0
for ($k = 0; $k -lt $n; $k++) {
    if ($ep -contains $k) { $cur++; if ($cur -gt $maxRun) { $maxRun = $cur } }
    else { if ($cur -gt 0) { $runs++ }; $cur = 0 }
}
if ($cur -gt 0) { $runs++ }
''
'EPISODES  band {0}, guidance on, v>{1:N1} m/s, wheel quiet (<{2:N2} deg/frame), |az_out noise| > {3:N1} deg:' -f $Noise, $MinV, $WheelQuietDeg, $AzNoiseDeg
'   {0} frames in {1} episodes (longest {2} frames = {3:N1} s) = {4:N1} % of the log, {5:N1} % of the guided frames' -f `
    $ep.Count, $runs, $maxRun, ($maxRun * 0.1), (100.0 * $ep.Count / $n), (100.0 * $ep.Count / [math]::Max(1, $guid))
if ($ep.Count -gt 0) {
    $pwE = @($ep | ForEach-Object { [math]::Abs($p05[$_]) })
    $whE = @($ep | ForEach-Object { [math]::Abs((Wrap180 ($wh[$_] - $wh[$_ - 1]))) })
    $azE = @($ep | ForEach-Object { [math]::Abs($n05[$_]) })
    '   inside: az noise p50 {0:N2} p99 {1:N2} deg | wheel step p50 {2:N3} p99 {3:N3} deg | pwm noise p50 {4:N1} p90 {5:N1} max {6:N1}' -f `
        (Pct $azE 0.5), (Pct $azE 0.99), (Pct $whE 0.5), (Pct $whE 0.99), (Pct $pwE 0.5), (Pct $pwE 0.9), (($pwE | Measure-Object -Maximum).Maximum)
    ''
    '   reception inside the episodes (att_q -1 = no per-epoch figure, 0 = degraded, 1 = clean):'
    '   att_q    : ' + ((@($ep | ForEach-Object { [int]$d.att_q[$_] }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
    '   out_snap : ' + ((@($ep | ForEach-Object { [int]$d.out_snap[$_] }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
    '   uni_hdgsd p50 ' + [math]::Round((Pct @($ep | ForEach-Object { $d.uni_hdgsd[$_] }) 0.5), 2) + '  max ' + [math]::Round(((@($ep | ForEach-Object { $d.uni_hdgsd[$_] })) | Measure-Object -Maximum).Maximum, 1)
    '   src      : ' + ((@($ep | ForEach-Object { $d.str.src[$_] }) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
    '   rej      : ' + ((@($ep | ForEach-Object { $d.str.rej[$_] }) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
    $worst = @($ep | Sort-Object { -[math]::Abs($nz[$_]) } | Select-Object -First 12)
    ''
    '   worst 12 az_out noise frames inside the episodes:'
    '        t      v  hq hdgSD  |  dAz_out  dAz_raw  dPsi   az_noise    tgt   dTgt    pwm   dWhl     yr  att_q snap src     rej'
    foreach ($k in $worst) {
        '{0,8:N1} {1,5:N2} {2,2} {3,7:N2} | {4,8:N2} {5,8:N2} {6,7:N2} {7,8:N2} {8,6:N2} {9,6:N2} {10,6} {11,6:N2} {12,6:N1} {13,5} {14,4} {15,-6} {16,-7}' -f `
            ($d.t[$k] / 1000.0), $d.v_mps[$k], $d.qf[$k], $d.uni_hdgsd[$k],
            (Wrap180 ($az[$k] - $az[$k - 1])), (Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1])),
            (Wrap180 ($d.psi_deg[$k] - $d.psi_deg[$k - 1])), $nz[$k], $tg[$k],
            (Wrap180 ($tg[$k] - $tg[$k - 1])), $pw[$k], (Wrap180 ($wh[$k] - $wh[$k - 1])), $d.yr[$k],
            [int]$d.att_q[$k], [int]$d.out_snap[$k], $d.str.src[$k], $d.str.rej[$k]
    }
}