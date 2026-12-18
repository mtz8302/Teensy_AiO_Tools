# _lag.ps1 - Wie viel Verzoegerung fuegt unsere Kette hinzu, bevor AgOpenGPS die Daten sieht?
# Methode: Kreuzkorrelation der HEADING-RATE (erste Differenz, 10-Hz-Log) zwischen dem
# Empfaenger-Attitude (col 5) und dem publizierten az_out (col 48) bzw. zwischen roher Roll
# (col 6) und der benutzten Roll (col 47). Verschiebung k in Schritten von 100 ms.
# Zusaetzlich die Altersfelder, die die Zustellung betreffen.
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }

foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  --- {0}' -f $f.Name
    $at = New-Object System.Collections.Generic.List[double]
    $az = New-Object System.Collections.Generic.List[double]
    $rr = New-Object System.Collections.Generic.List[double]
    $rb = New-Object System.Collections.Generic.List[double]
    $pa = New-Object System.Collections.Generic.List[double]
    $ia = New-Object System.Collections.Generic.List[double]
    $gp = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $v = N $p[3]; if (($v -ne $v) -or ($v -le 0.8)) { continue }
        $at.Add((N $p[5])); $az.Add((N $p[48])); $rr.Add((N $p[6])); $rb.Add((N $p[47]))
        $pa.Add((N $p[32])); $ia.Add((N $p[70])); $gp.Add((N $p[28]))
    }
    # Kreuzkorrelation der Raten
    foreach ($pair in @(@('Heading att->az_out', $at, $az), @('Roll raw->bridge', $rr, $rb))) {
        $nm = $pair[0]; $x = $pair[1]; $y = $pair[2]
        $best = -9; $bestC = -2.0
        for ($k = -5; $k -le 5; $k++) {
            $sx = 0.0; $sy = 0.0; $sxy = 0.0; $sxx = 0.0; $syy = 0.0; $c = 0
            for ($i = 1; $i -lt $x.Count; $i++) {
                $j = $i + $k
                if (($j -lt 1) -or ($j -ge $y.Count)) { continue }
                $a1 = W ($x[$i] - $x[$i - 1]); $a2 = W ($y[$j] - $y[$j - 1])
                if (($a1 -ne $a1) -or ($a2 -ne $a2)) { continue }
                if (([math]::Abs($a1) -gt 3) -or ([math]::Abs($a2) -gt 3)) { continue }
                $sx += $a1; $sy += $a2; $sxy += $a1 * $a2; $sxx += $a1 * $a1; $syy += $a2 * $a2; $c++
            }
            if ($c -lt 30) { continue }
            $den = [math]::Sqrt(($c * $sxx - $sx * $sx) * ($c * $syy - $sy * $sy))
            if ($den -le 0) { continue }
            $corr = ($c * $sxy - $sx * $sy) / $den
            if ($corr -gt $bestC) { $bestC = $corr; $best = $k }
        }
        '     {0,-20} beste Verschiebung {1,3} Schritte = {2,5:N0} ms  (r={3:N3}, n={4})' -f $nm, $best, (100.0 * $best), $bestC, $x.Count
    }
    '     Alter: pos_age p50 {0,5:N0} p90 {1,5:N0} ms | imu_age p50 {2,5:N0} p90 {3,5:N0} ms | gap p50 {4,5:N0} p90 {5,5:N0} ms' -f (Pk $pa 0.5), (Pk $pa 0.9), (Pk $ia 0.5), (Pk $ia 0.9), (Pk $gp 0.5), (Pk $gp 0.9)
}
