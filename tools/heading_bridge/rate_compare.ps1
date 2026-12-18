param([string]$Filter = '*9-42*', [double]$WheelbaseM = 2.14, [double]$MinWheelDeg = 10.0,
      [int]$MinSteadyFrames = 8, [double]$MaxDWheel = 1.0)

# Why does the window estimator read k = 1.1...2.0 while the CIRCLE measurement reads
# 0.86...1.10 on the same data? Both compare a measured heading change with the model
# 57.3*v*tan(delta)/L - the only difference is WHICH heading: the estimator uses the RAW
# receiver attitude (col 6), the circle tool used the FILTER output (col 12 = psi).
# This prints all three rates on the same steady plateaus.
# Columns (0-based): 1 t, 4 v, 6 att, 10 fixQ, 11 wheel, 12 psi, 16 state, 37 rev
function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

$f = (Get-ChildItem -Path . -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'log not found'; exit 1 }
$t = [System.IO.File]::ReadAllText($f)
$L = $t -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$r = New-Object System.Collections.Generic.List[object]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 53) { continue }
    $r.Add([pscustomobject]@{ t=[double]$g[1]; v=[double]$g[4]; att=[double]$g[6]; fixQ=[int]$g[10]
        wheel=[double]$g[11]; psi=[double]$g[12]; state=$g[16]; rev=[int]$g[37] })
}
$n = $r.Count
if ($n -lt 200) { 'too few frames'; exit 1 }
$r57 = 57.29577951308232; $rad0 = [math]::PI / 180.0
$ratAtt = New-Object System.Collections.Generic.List[double]
$ratPsi = New-Object System.Collections.Generic.List[double]
$absAtt = New-Object System.Collections.Generic.List[double]
$absPsi = New-Object System.Collections.Generic.List[double]
$absMod = New-Object System.Collections.Generic.List[double]
$i = 1
while ($i -lt $n) {
    # find a steady stretch: wheel quiet, |wheel| >= MinWheelDeg, LIVE, forward, fixQ 4
    if ($r[$i].state -ne 'LIVE' -or $r[$i].rev -eq 1 -or $r[$i].fixQ -lt 4 -or
        [math]::Abs($r[$i].wheel) -lt $MinWheelDeg) { $i++; continue }
    $j = $i
    while (($j + 1) -lt $n -and ($r[$j+1].state -eq 'LIVE') -and ($r[$j+1].rev -eq 0) -and
           ($r[$j+1].fixQ -ge 4) -and
           ([math]::Abs($r[$j+1].wheel - $r[$j].wheel) -le $MaxDWheel)) { $j++ }
    if (($j - $i) -ge $MinSteadyFrames) {
        $T = ($r[$j].t - $r[$i].t) / 1000.0
        $dAtt = Wrap180 ($r[$j].att - $r[$i].att)
        $dPsi = Wrap180 ($r[$j].psi - $r[$i].psi)
        $wmed = 0.0; $cnt = 0
        for ($k = $i; $k -le $j; $k++) { $wmed += $r[$k].wheel; $cnt++ }
        $wmed = $wmed / $cnt
        $vmed = 0.0; $cnt = 0
        for ($k = $i; $k -le $j; $k++) { $vmed += $r[$k].v; $cnt++ }
        $vmed = $vmed / $cnt
        $mod = $r57 * $vmed * [math]::Tan($wmed * $rad0) / $WheelbaseM * $T
        if ([math]::Abs($mod) -gt 1.0) {
            $ratAtt.Add($dAtt / $mod); $ratPsi.Add($dPsi / $mod)
            $absAtt.Add([math]::Abs($dAtt) / $T); $absPsi.Add([math]::Abs($dPsi) / $T)
            $absMod.Add([math]::Abs($mod) / $T)
        }
        $i = $j + 1
    } else { $i++ }
}
Write-Host ('== ' + (Split-Path $f -Leaf) + ('   steady plateaus: {0}   (|wheel| >= {1:N0} deg, >= {2} frames, forward, RTK)' -f $ratAtt.Count, $MinWheelDeg, $MinSteadyFrames))
if ($ratAtt.Count -lt 5) { 'not enough plateaus'; exit 0 }
Write-Host ('   rate deg/s on the plateaus: raw att p50 {0:N2} p90 {1:N2}   psi p50 {2:N2} p90 {3:N2}   model p50 {4:N2} p90 {5:N2}' -f `
    (Pct $absAtt 0.5), (Pct $absAtt 0.9), (Pct $absPsi 0.5), (Pct $absPsi 0.9), (Pct $absMod 0.5), (Pct $absMod 0.9))
Write-Host ('   ratio to the model, raw att: p10 {0:N3} p50 {1:N3} p90 {2:N3}' -f `
    (Pct $ratAtt 0.1), (Pct $ratAtt 0.5), (Pct $ratAtt 0.9))
Write-Host ('   ratio to the model, psi    : p10 {0:N3} p50 {1:N3} p90 {2:N3}' -f `
    (Pct $ratPsi 0.1), (Pct $ratPsi 0.5), (Pct $ratPsi 0.9))
Write-Host '   A ratio of 1.000 means the reported wheel angle and the geometry agree, so for'
Write-Host '   small angles the ratio IS the scale k. The model rate already uses tan(wheel).'
