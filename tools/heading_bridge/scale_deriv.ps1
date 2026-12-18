param([string]$Filter = '*9-42*', [double]$WheelbaseM = 2.14, [int]$Win = 5, [int]$Space = 10,
      [double]$MinDeltaWheel = 3.0, [double]$MaxAbsWheel = 20.0, [double]$MinSpeed = 0.8,
      [double]$QuietInWin = 2.0)

# Operator idea (2026-09-27), differential form. From  omega = v * tan(delta_eff) / L
# with delta_eff = k * delta_rep + b  we get, differentiating in time:
#
#     d(omega)/dt = (v * k / L) * sec^2(delta_eff) * d(delta_rep)/dt
#
# For |delta| below ~20 deg sec^2 <= 1.13 (bounded error), so the RATIO of the two
# increments is a direct read-out of the scale:
#
#     k = L * d(omega) / (v * d(delta_rep))
#
# Why this is the right estimator: the wheel angle offset b cancels exactly (it is a
# constant) and so does any constant heading offset. Nothing else is needed - speed is
# VTG/Doppler only (consecutive windows use the same source), which the operator
# confirmed is the only speed signal and which measured 2...3 % spread even under
# trees. Both windows must themselves be quiescent, otherwise the chord of omega
# averages the very steering change that we want to measure.
#
# Columns: 4 v, 11 wheel, 12 psi, 16 state

function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }
function Rate($ts, $ps, $i, $Win) {
    $dt = ($ts[$i] - $ts[$i-$Win]) / 1000.0
    if ($dt -lt 0.2) { return [double]::NaN }
    return ((Wrap180 ($ps[$i] - $ps[$i-$Win])) / $dt) * [math]::PI / 180.0     # rad/s
}

$f = (Get-ChildItem -Path '.' -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'no log found'; exit 1 }
Write-Host ('== ' + (Split-Path $f -Leaf) + ('   L = {0:N2} m   window {1:N1} s, spacing {2:N1} s' -f $WheelbaseM, ($Win*0.1), ($Space*0.1)))

$t = [System.IO.File]::ReadAllText($f)
$L = $t -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$ts = New-Object System.Collections.Generic.List[double]
$vs = New-Object System.Collections.Generic.List[double]
$ws = New-Object System.Collections.Generic.List[double]
$ps = New-Object System.Collections.Generic.List[double]
$ok = New-Object System.Collections.Generic.List[bool]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 37) { continue }
    $ts.Add([double]$g[1]); $vs.Add([double]$g[4]); $ws.Add([double]$g[11])
    $ps.Add([double]$g[12]); $ok.Add($g[16] -eq 'LIVE')
}
if ($ts.Count -lt 200) { 'too few frames'; exit 1 }

$ks = New-Object System.Collections.Generic.List[double]
$kmid = New-Object System.Collections.Generic.List[double]
$kabs = New-Object System.Collections.Generic.List[double]
$kvel = New-Object System.Collections.Generic.List[double]
for ($i = $Win; $i -lt $ts.Count - $Space; $i++) {
    $j = $i + $Space
    if (-not ($ok[$i] -and $ok[$i-$Win] -and $ok[$j] -and $ok[$j-$Win])) { continue }
    if ([math]::Abs($ws[$i] - $ws[$i-$Win]) -gt $QuietInWin) { continue }
    if ([math]::Abs($ws[$j] - $ws[$j-$Win]) -gt $QuietInWin) { continue }
    $dW = $ws[$j] - $ws[$i]
    if ([math]::Abs($dW) -lt $MinDeltaWheel) { continue }
    if ([math]::Abs($ws[$i]) -gt $MaxAbsWheel -or [math]::Abs($ws[$j]) -gt $MaxAbsWheel) { continue }
    if ($vs[$i] -lt $MinSpeed -or $vs[$j] -lt $MinSpeed) { continue }
    $w1 = Rate $ts $ps $i $Win
    $w2 = Rate $ts $ps $j $Win
    if ([double]::IsNaN($w1) -or [double]::IsNaN($w2)) { continue }
    $v = 0.5 * ($vs[$i] + $vs[$j])
    $k = $WheelbaseM * ($w2 - $w1) / ($v * ($dW * [math]::PI / 180.0))
    if ([math]::Abs($k) -gt 4.0) { continue }          # far outside anything sane
    $ks.Add($k)
    if ([math]::Abs(0.5 * ($ws[$i] + $ws[$j])) -le 8.0) { $kmid.Add($k) }
    if ([math]::Abs($ws[$i]) -le 5.0 -or [math]::Abs($ws[$j]) -le 5.0) { $kabs.Add($k) }
    if ($v -lt 1.5) { $kvel.Add($k) }
}
$n = $ks.Count
if ($n -lt 30) { Write-Host ('   only {0} usable increments (need |d wheel| >= {1:N1} deg)' -f $n, $MinDeltaWheel); exit 0 }

Write-Host ('   increments used: {0}   (each window internally quiet <= {1:N1} deg, |wheel| <= {2:N0} deg, v >= {3:N1} m/s)' -f `
    $n, $QuietInWin, $MaxAbsWheel, $MinSpeed)
Write-Host ('   steer scale k = L * d(omega) / (v * d(delta_rep)):')
$p10 = Pct $ks 0.10; $p25 = Pct $ks 0.25; $p50 = Pct $ks 0.50; $p75 = Pct $ks 0.75; $p90 = Pct $ks 0.90
$kmean = ($ks | Measure-Object -Average).Average
Write-Host ('      p10 {0:N3}   p25 {1:N3}   p50 {2:N3}   p75 {3:N3}   p90 {4:N3}   mean {5:N3}' -f $p10, $p25, $p50, $p75, $p90, $kmean)
if ($kmid.Count -gt 20) { $m = Pct $kmid 0.5; Write-Host ('      |wheel| <= 8 deg (sec^2 < 1.02): p50 {0:N3}  n {1}' -f $m, $kmid.Count) }
if ($kabs.Count -gt 20) { $m = Pct $kabs 0.5; Write-Host ('      crossing 0 deg  (offset cancels best): p50 {0:N3}  n {1}' -f $m, $kabs.Count) }
if ($kvel.Count -gt 20) { $m = Pct $kvel 0.5; Write-Host ('      slow, v < 1.5 m/s  (doppler noisiest): p50 {0:N3}  n {1}' -f $m, $kvel.Count) }
Write-Host '   k = 1.000 with p10..p90 straddling 1 => reported wheel angle matches the model,'
Write-Host '   so a model-rate gate may trust it; k consistently != 1 => gate must use the learned k.'
