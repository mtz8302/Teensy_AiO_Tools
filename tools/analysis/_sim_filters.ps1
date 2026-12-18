# _sim_filters.ps1 - Simulationen auf den echten 10-09-Logs.
# SIM A: Vorschlag "0,7 alt / 0,3 neu" auf das Heading - Rauschgewinn vs. Phasenpreis.
# SIM B: Ueberbrueckung: psi ueber die ECHTE Ausfallluecke vorwaerts rechnen (Modell aus dem
#        Lenkwinkel dieser Fahrt) und mit der Lage vergleichen, wenn sie zurueckkommt
#        -> rahmenfrei, kein Offset und keine Referenz noetig.
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Std($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; $m = $s / $a.Count; $q = 0.0; foreach ($x in $a) { $q += ($x - $m) * ($x - $m) }; return [math]::Sqrt($q / ($a.Count - 1)) }
function Med($a3) { $b = @($a3 | Sort-Object); if ($b.Count -eq 0) { return 0.0 }; return $b[[int][math]::Floor($b.Count / 2)] }
function Jit($l) { $d = New-Object System.Collections.Generic.List[double]; for ($i = 2; $i -lt $l.Count; $i++) { $d.Add((W (($l[$i] - $l[$i - 1]) - ($l[$i - 1] - $l[$i - 2])))) }; return (Std $d) / [math]::Sqrt(6.0) }
function LagK($l1, $l2) { $best = 0; $bestC = -2.0; for ($k = -3; $k -le 3; $k++) { $sx = 0.0; $sy = 0.0; $sxy = 0.0; $sxx = 0.0; $syy = 0.0; $c = 0; for ($i = 1; $i -lt $l1.Count; $i++) { $j = $i + $k; if (($j -lt 1) -or ($j -ge $l2.Count)) { continue }; $x = W ($l1[$i] - $l1[$i - 1]); $y = W ($l2[$j] - $l2[$j - 1]); if (([math]::Abs($x) -gt 3) -or ([math]::Abs($y) -gt 3)) { continue }; $sx += $x; $sy += $y; $sxy += $x * $y; $sxx += $x * $x; $syy += $y * $y; $c++ }; if ($c -lt 20) { continue }; $den = [math]::Sqrt(($c * $sxx - $sx * $sx) * ($c * $syy - $sy * $sy)); if ($den -le 0) { continue }; $r = ($c * $sxy - $sx * $sy) / $den; if ($r -gt $bestC) { $bestC = $r; $best = $k } }; return $best }
$L = 2.1
$DEG = 57.29577951308232
$RAD = 0.017453292519943295

foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  === {0}' -f $f.Name
    $t = New-Object System.Collections.Generic.List[double]
    $v = New-Object System.Collections.Generic.List[double]
    $wh = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]
    $aq = New-Object System.Collections.Generic.List[double]
    $sd = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $t.Add((N $p[0])); $v.Add((N $p[3])); $wh.Add((N $p[10])); $at.Add((N $p[5])); $aq.Add((N $p[91])); $sd.Add((N $p[89]))
    }
    $n = $t.Count; if ($n -lt 100) { continue }

    # ---------- SIM A ----------
    $raw = New-Object System.Collections.Generic.List[double]
    $f1 = New-Object System.Collections.Generic.List[double]
    $f2 = New-Object System.Collections.Generic.List[double]
    $alpha = 0.3; $tau = 0.1 * (1.0 - $alpha) / $alpha
    $s1 = [double]::NaN; $w = 0.0
    for ($i = 1; $i -lt $n; $i++) {
        if (($v[$i] -ne $v[$i]) -or ($v[$i] -lt 0.6) -or ($v[$i] -gt 3.0)) { continue }
        if (([math]::Abs($wh[$i]) -gt 5.0) -or ($aq[$i] -ne 1) -or ($sd[$i] -gt 1.2)) { continue }
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0; if (($dt -le 0.005) -or ($dt -gt 0.5)) { continue }
        if ($at[$i] -ne $at[$i]) { continue }
        $raw.Add($at[$i])
        if ($s1 -ne $s1) { $s1 = $at[$i]; $w = 0.0 }
        $prev = $s1
        $s1 = $s1 + $alpha * (W ($at[$i] - $s1))
        if ($dt -gt 0) { $w = (W ($s1 - $prev)) / $dt }
        $f1.Add($s1)
        $f2.Add($s1 + $w * $tau)
    }
    if ($raw.Count -gt 40) {
        '     SIM A (gerade, |Lenkwinkel|<5 Grad, v 0,6-3 m/s, Lage sauber): n={0}' -f $raw.Count
        '        roh                Rausch-sigma {0,6:N3} Grad' -f (Jit $raw)
        '        0,7/0,3            Rausch-sigma {0,6:N3} Grad (Faktor {1:N2})  Phase gegen roh {2,3} Frames = {3,4:N0} ms' -f (Jit $f1), ((Jit $raw) / (Jit $f1)), (LagK $raw $f1), (100.0 * (LagK $raw $f1))
        '        0,7/0,3 + Vorhalt  Rausch-sigma {0,6:N3} Grad (Faktor {1:N2})  Phase gegen roh {2,3} Frames = {3,4:N0} ms' -f (Jit $f2), ((Jit $raw) / (Jit $f2)), (LagK $raw $f2), (100.0 * (LagK $raw $f2))
    }

    # ---------- SIM B: Ueberbrueckung ----------
    $gapN = New-Object System.Collections.Generic.List[double]
    $eRaw = New-Object System.Collections.Generic.List[double]
    $eLpf = New-Object System.Collections.Generic.List[double]
    $eMed = New-Object System.Collections.Generic.List[double]
    $eHold = New-Object System.Collections.Generic.List[double]
    $eSigned = New-Object System.Collections.Generic.List[double]
    $trueCh = New-Object System.Collections.Generic.List[double]
    $i = 1
    while ($i -lt ($n - 1)) {
        $goodBefore = ($aq[$i - 1] -eq 1) -and ($sd[$i - 1] -le 1.2) -and ($at[$i - 1] -eq $at[$i - 1])
        $bad = (($aq[$i] -ne 1) -or ($sd[$i] -gt 1.5))
        if ($goodBefore -and $bad -and ($v[$i] -eq $v[$i]) -and ($v[$i] -gt 0.8) -and ($at[$i] -eq $at[$i])) {
            $psi0 = $at[$i - 1]
            $pRaw = $psi0; $pLpf = $psi0; $pMed = $psi0; $pHold = $psi0
            $whHold = $wh[$i]; $sLpf = $wh[$i]
            $hist = New-Object System.Collections.Generic.List[double]
            $dur = 0.0
            $j = $i
            while (($j -lt $n) -and (($aq[$j] -ne 1) -or ($sd[$j] -gt 1.2))) {
                if (($v[$j] -eq $v[$j]) -and ($wh[$j] -eq $wh[$j])) {
                    $dt = ($t[$j] - $t[$j - 1]) / 1000.0
                    if (($dt -gt 0.005) -and ($dt -lt 0.5)) {
                        $hist.Add($wh[$j]); if ($hist.Count -gt 5) { $hist.RemoveAt(0) }
                        $sLpf = $sLpf + 0.3 * ($wh[$j] - $sLpf)
                        $k = $v[$j] / $L * $dt * $DEG
                        $pRaw += $k * [math]::Tan($wh[$j] * $RAD)
                        $pLpf += $k * [math]::Tan($sLpf * $RAD)
                        $pMed += $k * [math]::Tan((Med $hist.ToArray()) * $RAD)
                        $pHold += $k * [math]::Tan($whHold * $RAD)
                        $dur += $dt
                    }
                }
                $j++
            }
            if (($j -lt $n) -and ($dur -gt 1.0) -and ($at[$j] -eq $at[$j])) {
                if ($dur -gt 8.0) { $dur = 8.0 }
                $gapN.Add($dur)
                $eRaw.Add([math]::Abs((W ($pRaw - $at[$j]))))
                $eLpf.Add([math]::Abs((W ($pLpf - $at[$j]))))
                $eMed.Add([math]::Abs((W ($pMed - $at[$j]))))
                $eHold.Add([math]::Abs((W ($pHold - $at[$j]))))
                $eSigned.Add((W ($pRaw - $at[$j])))
                $trueCh.Add([math]::Abs((W ($at[$j] - $psi0))))
            }
            $i = $j
        }
        $i++
    }
    if ($gapN.Count -gt 0) {
        '     SIM B Luecken (vorher Lage sauber, dann kaputt, v>0,8 m/s): n={0}  Dauer p50 {1:N1}s max {2:N1}s' -f $gapN.Count, (Pk $gapN 0.5), (Pk $gapN 1.0)
        '        die Lage hat sich in der Luecke REAL um p50 {0:N2} Grad gedreht (p90 {1:N2})' -f (Pk $trueCh 0.5), (Pk $trueCh 0.9)
        '        Vorhersagefehler am Ende (Grad):  Lenkwinkel roh        p50 {0,6:N2} p90 {1,6:N2}  |  geglaettet p50 {2,6:N2} p90 {3,6:N2}' -f (Pk $eRaw 0.5), (Pk $eRaw 0.9), (Pk $eLpf 0.5), (Pk $eLpf 0.9)
        '                                          Median-5              p50 {0,6:N2} p90 {1,6:N2}  |  GEHALTEN   p50 {2,6:N2} p90 {3,6:N2}' -f (Pk $eMed 0.5), (Pk $eMed 0.9), (Pk $eHold 0.5), (Pk $eHold 0.9)
        '        Vorzeichen des roh-Fehlers (Mittel {0,6:N2} Grad => Vorzeichenfehler/Vorzeichenbias, wenn betragsmassig gross)' -f (([double](($eSigned.ToArray() | Measure-Object -Average).Average)))
        '        Lesart: Vorhersagefehler >> echte Drehung = das Modell erzeugt die Fehler, nicht der Ausfall.'
    } else { '     SIM B: keine auswertbaren Luecken' }
}
