# _noise.ps1 - Ist Mitteln die richtige Antwort? Rauschen vs. Bias quantifizieren.
# Methode: Zweite Differenz als Rauschschaetzer fuer ein glattes Signal + weisses Rauschen:
#   d2[i] = x[i] - 2x[i-1] + x[i-2]   ->  std(d2) = sqrt(6) * sigma_noise
# Dann: was traegt das Rauschen ueber 10 s in psi ein (Random Walk) vs. was traegt ein Bias ein.
# Zusaetzlich: ist psi_att ein Bias (Vorzeichen konstant) oder Rauschen?
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Std($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; $m = $s / $a.Count; $q = 0.0; foreach ($x in $a) { $q += ($x - $m) * ($x - $m) }; return [math]::Sqrt($q / ($a.Count - 1)) }
function Mean($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; return $s / $a.Count }

$L = 2.1
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  === {0}' -f $f.Name
    $wh = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]
    $tr = New-Object System.Collections.Generic.List[double]
    $paGood = New-Object System.Collections.Generic.List[double]
    $paBad = New-Object System.Collections.Generic.List[double]
    $vSum = New-Object System.Collections.Generic.List[double]
    $h1 = New-Object System.Collections.Generic.List[double]
    $h2 = New-Object System.Collections.Generic.List[double]
    $h3 = New-Object System.Collections.Generic.List[double]
    $h4 = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $v = N $p[3]
        if (($v -ne $v) -or ($v -le 1.0)) { continue }
        $aq = N $p[91]; $sd = N $p[89]
        $w = N $p[10]; $a = N $p[5]; $t = N $p[62]; $pa = N $p[58]
        $h1.Add($w); $h2.Add($a); $h3.Add($t)
        if (($aq -eq 1) -and ($sd -le 1.0)) { $h4.Add($pa) } else { if ($pa -eq $pa) { $paBad.Add($pa) } }
        if ($pa -eq $pa) { if (($aq -eq 1) -and ($sd -le 1.0)) { $paGood.Add($pa) } }
        $vSum.Add($v)
    }
    if ($h1.Count -lt 20) { '     zu wenig Daten'; continue }
    function Sig($lst) { $d = New-Object System.Collections.Generic.List[double]; for ($i = 2; $i -lt $lst.Count; $i++) { $d.Add($lst[$i] - 2.0 * $lst[$i - 1] + $lst[$i - 2]) }; return (Std $d) / [math]::Sqrt(6.0) }
    function SigW($lst, [bool]$wrap) { $d = New-Object System.Collections.Generic.List[double]; for ($i = 2; $i -lt $lst.Count; $i++) { if ($wrap) { $x = W ($lst[$i] - $lst[$i - 1]); $y = W ($lst[$i - 1] - $lst[$i - 2]); $d.Add((W ($x - $y))) } else { $d.Add($lst[$i] - 2.0 * $lst[$i - 1] + $lst[$i - 2]) } }; return (Std $d) / [math]::Sqrt(6.0) }
    $sW = Sig $h1; $sA = SigW $h2 $true; $sT = SigW $h3 $true
    $vM = Mean $vSum
    $wNoise = ($vM / $L) * $sW * 57.29577951308232
    '     v mittel {0,5:N2} m/s   |  Rauschen (sigma)  Lenkwinkel {1,5:N3} Grad  (-> {2,5:N3} Grad/s Gierrate!)  |  Dual-Heading {3,5:N3} Grad  |  Kurs(aus Position) {4,5:N3} Grad' -f $vM, $sW, $wNoise, $sA, $sT
    '     Wirkung in psi ueber 10 s:  Rauschen-Anteil (Random Walk, tau 0,1 s) {0,5:N2} Grad   |   Bias-Anteil bei nur 0,5 Grad/s: {1,5:N1} Grad   |   bei 1,5 Grad/s: {2,5:N1} Grad' -f ($wNoise * [math]::Sqrt(10.0 * 0.1)), (0.5 * 10.0), (1.5 * 10.0)
    '     psi_att  bei GUTER Lage: Mittel {0,7:N2} sigma {1,6:N2} (n={2,5})  -> das ist der Restfehler, den Mitteln NICHT entfernt (Bias/Offset)' -f (Mean $paGood), (Std $paGood), $paGood.Count
    '     psi_att  bei SCHLECHTER Lage: Mittel {0,7:N2} sigma {1,6:N2} (n={2,5})' -f (Mean $paBad), (Std $paBad), $paBad.Count
    '     Vergleich: Mitteln ueber 5 Samples reduziert das Weissrauschen um Faktor {0:N2} (sigma -> {1:N2}), kostet aber {(5-1)/2*100:N0} ms Gruppenlaufzeit' -f [math]::Sqrt(5.0), (1.0 / [math]::Sqrt(5.0))
}
