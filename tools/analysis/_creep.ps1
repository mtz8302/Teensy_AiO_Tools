# _creep.ps1 - Schleichfahrt-Diagnose: (1) Flap-Beweis (az~att vs Fallback), (2) Form (Peaks vs Schwingen),
# (3) Gleitmittel 0.2/0.1/0.05/0.02 bei v<1.5 km/h und |Lenkwinkel|<5 Grad, zeitrichtig normiert.
param([string]$Filter = '2026-10-10 15-55*')
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Mean($l) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; return $s / $a.Count }
function Std($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $ss = 0.0; foreach ($x in $a) { $ss += $x }; $mm = $ss / $a.Count; $q = 0.0; foreach ($x in $a) { $q += ($x - $mm) * ($x - $mm) }; return [math]::Sqrt($q / ($a.Count - 1)) }
$file = (Get-ChildItem -File -Filter $Filter | Select-Object -First 1)
if ($null -eq $file) { 'kein Log gefunden'; exit }
'=== {0}' -f $file.Name
$t = New-Object System.Collections.Generic.List[double]; $v3 = New-Object System.Collections.Generic.List[double]
$wh = New-Object System.Collections.Generic.List[double]; $az = New-Object System.Collections.Generic.List[double]
$at = New-Object System.Collections.Generic.List[double]
foreach ($m in [regex]::Matches([IO.File]::ReadAllText($file.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
    $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
    $t.Add((N $p[0])); $v3.Add((N $p[3])); $wh.Add((N $p[10])); $az.Add((N $p[48])); $at.Add((N $p[5]))
}
$n = $t.Count; 'Frames {0}' -f $n
$mode = 0; $dur = New-Object System.Collections.Generic.List[double]; $run = 0; $lastM = -1
$jA = New-Object System.Collections.Generic.List[double]; $jF = New-Object System.Collections.Generic.List[double]
$d = New-Object System.Collections.Generic.List[double]; $small = 0; $xch = 0; $lastS = 0; $cnt = 0; $longRuns = 0; $rlen = 0
for ($i = 1; $i -lt $n; $i++) {
    $dt = ($t[$i] - $t[$i - 1]) / 1000.0
    if (($dt -le 0.005) -or ($dt -gt 0.5)) { continue }
    if (($v3[$i] -ne $v3[$i]) -or ($v3[$i] -ge 0.42)) { $lastM = -1; continue }
    if (($wh[$i] -ne $wh[$i]) -or ([math]::Abs($wh[$i]) -ge 5.0)) { $lastM = -1; continue }
    if (($az[$i] -ne $az[$i]) -or ($az[$i - 1] -ne $az[$i - 1])) { continue }
    if ($at[$i] -eq $at[$i]) {
        $isAtt = 1; if ([math]::Abs((W ($az[$i] - $at[$i]))) -gt 1.0) { $isAtt = 0 }
        $step = [math]::Abs((W ($az[$i] - $az[$i - 1]))) / $dt
        if ($isAtt -eq 1) { $jA.Add($step) } else { $jF.Add($step) }
        if ($isAtt -eq $lastM) { $run++ } else { if ($lastM -ge 0) { $dur.Add($run) }; $run = 1; $lastM = $isAtt }
    }
    $dd = (W ($az[$i] - $az[$i - 1])); $ad = [math]::Abs($dd); $cnt++
    $d.Add($ad); if ($ad -lt 0.1) { $small++ }
    $s = [math]::Sign($dd)
    if ($s -ne 0) { if ($lastS -ne 0 -and $s -ne $lastS) { $xch++; if ($rlen -ge 5) { $longRuns++ }; $rlen = 1 } else { $rlen++ }; $lastS = $s }
}
if ($lastM -ge 0) { $dur.Add($run) }
'FLAP: {0} Moduswechsel, Phasendauer Mittel {1:N1} p90 {2:N0} Frames' -f $dur.Count, (Mean $dur), (Pk $dur 0.9)
'      Lage publiziert: n={0,5}  Sprungrate p50 {1,6:N2} p90 {2,6:N2} Grad/s' -f $jA.Count, (Pk $jA 0.5), (Pk $jA 0.9)
'      Fallback/psi  : n={0,5}  Sprungrate p50 {1,6:N2} p90 {2,6:N2} Grad/s' -f $jF.Count, (Pk $jF 0.5), (Pk $jF 0.9)
'FORM (n={0}): |d| p50 {1,6:N2} p90 {2,6:N2} max {3,7:N2} Grad | Anteil <0.1 Grad {4,5:N1}% | max/mean {5,6:N1} | Vorzeichenwechsel {6,5:N1}% | Laeufe >=5 Frames {7}' -f `
    $cnt, (Pk $d 0.5), (Pk $d 0.9), (Pk $d 1.0), (100.0 * $small / [math]::Max(1, $cnt)), ((Pk $d 1.0) / [math]::Max(1.0E-9, (Mean $d))), (100.0 * $xch / [math]::Max(1, $cnt)), $longRuns
foreach ($al in @(0.2, 0.1, 0.05, 0.02)) {
    $tau = 0.1 * (1.0 - $al) / $al
    $s = [double]::NaN; $raw = New-Object System.Collections.Generic.List[double]; $flt = New-Object System.Collections.Generic.List[double]
    $dev = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $n; $i++) {
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0
        if (($dt -le 0.005) -or ($dt -gt 0.5) -or ($az[$i] -ne $az[$i])) { continue }
        if ($s -ne $s) { $s = $az[$i] }
        if (($v3[$i] -eq $v3[$i]) -and ($v3[$i] -lt 0.42) -and ($wh[$i] -eq $wh[$i]) -and ([math]::Abs($wh[$i]) -lt 5.0) -and ($at[$i] -eq $at[$i])) {
            $a = $dt / $tau; if ($a -gt 1.0) { $a = 1.0 }
            $s = $s + $a * (W ($az[$i] - $s))
            $raw.Add($az[$i]); $flt.Add($s); $dev.Add([math]::Abs((W ($s - $az[$i]))))
        }
    }
    if ($flt.Count -gt 30) {
        $jr = New-Object System.Collections.Generic.List[double]; $jf = New-Object System.Collections.Generic.List[double]
        for ($k = 2; $k -lt $flt.Count; $k++) { $jr.Add((W (($raw[$k] - $raw[$k - 1]) - ($raw[$k - 1] - $raw[$k - 2])))); $jf.Add((W (($flt[$k] - $flt[$k - 1]) - ($flt[$k - 1] - $flt[$k - 2])))) }
        '{0,5:N2}/1  tau {1,5:N2}s  Rauschen {2,6:N3} -> {3,6:N3}  (Faktor {4,5:N1})   Abweichung vom Rohwert p50 {5,6:N2} max {6,6:N2} Grad' -f `
            (1.0 - $al), $tau, ((Std $jr) / [math]::Sqrt(6.0)), ((Std $jf) / [math]::Sqrt(6.0)), (((Std $jr) / [math]::Sqrt(6.0)) / [math]::Max(1.0E-9, ((Std $jf) / [math]::Sqrt(6.0)))), (Pk $dev 0.5), (Pk $dev 1.0)
    }
}
