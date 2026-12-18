# _sim_stage.ps1 - Betreiber-Vorgabe simulieren:
#   Alpha (Gewicht NEU) = 0,2  wenn |Lenkwinkel| <= 4 Grad UND v <= 2 m/s
#                       = 0,3  wenn |Lenkwinkel| <= 6 Grad UND v <= 3 m/s
#                       = 0,5  sonst
#   angewendet auf HEADING (col 5) und LENKWINKEL (col 10), jeweils 1. Ordnung IIR.
# Gemessen: Rauschgewinn (2. Differenz), Phasenverschiebung gegen roh (Kreuzkorrelation),
# mittlere Abweichung vom Rohwert, und - entscheidend - die UEBERBRUECKUNG mit dem
# gestaffelt gefilterten Lenkwinkel.
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Std($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; $m = $s / $a.Count; $q = 0.0; foreach ($x in $a) { $q += ($x - $m) * ($x - $m) }; return [math]::Sqrt($q / ($a.Count - 1)) }
function Rms($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x * $x }; return [math]::Sqrt($s / $a.Count) }
function Jit($l, [bool]$wrap) { $d = New-Object System.Collections.Generic.List[double]; for ($i = 2; $i -lt $l.Count; $i++) { if ($wrap) { $d.Add((W ((W ($l[$i] - $l[$i - 1])) - (W ($l[$i - 1] - $l[$i - 2]))))) } else { $d.Add($l[$i] - 2.0 * $l[$i - 1] + $l[$i - 2]) } }; return (Std $d) / [math]::Sqrt(6.0) }
function LagK($l1, $l2) { $best = 0; $bestC = -2.0; for ($k = -5; $k -le 5; $k++) { $sx = 0.0; $sy = 0.0; $sxy = 0.0; $sxx = 0.0; $syy = 0.0; $c = 0; for ($i = 1; $i -lt $l1.Count; $i++) { $j = $i + $k; if (($j -lt 1) -or ($j -ge $l2.Count)) { continue }; $x = $l1[$i] - $l1[$i - 1]; $y = $l2[$j] - $l2[$j - 1]; if (([math]::Abs($x) -gt 1.0) -or ([math]::Abs($y) -gt 1.0)) { continue }; $sx += $x; $sy += $y; $sxy += $x * $y; $sxx += $x * $x; $syy += $y * $y; $c++ }; if ($c -lt 30) { continue }; $den = [math]::Sqrt(($c * $sxx - $sx * $sx) * ($c * $syy - $sy * $sy)); if ($den -le 0) { continue }; $r = ($c * $sxy - $sx * $sy) / $den; if ($r -gt $bestC) { $bestC = $r; $best = $k } }; return $best }
function AlphaOf([double]$dw, [double]$vv) { $aw = [math]::Abs($dw); if (($aw -le 4.0) -and ($vv -le 2.0)) { return 0.2 }; if (($aw -le 6.0) -and ($vv -le 3.0)) { return 0.3 }; return 0.5 }
$L = 2.1; $DEG = 57.29577951308232; $RAD = 0.017453292519943295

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

    # ---- beide Reihen gestaffelt filtern (Alpha aus ROH-Werten entschieden) ----
    $rH = New-Object System.Collections.Generic.List[double]; $fH = New-Object System.Collections.Generic.List[double]
    $rW = New-Object System.Collections.Generic.List[double]; $fW = New-Object System.Collections.Generic.List[double]
    $dH = New-Object System.Collections.Generic.List[double]; $dW = New-Object System.Collections.Generic.List[double]
    $c2 = 0; $c3 = 0; $c5 = 0
    $sH = [double]::NaN; $sW = [double]::NaN
    for ($i = 1; $i -lt $n; $i++) {
        if (($v[$i] -ne $v[$i]) -or ($wh[$i] -ne $wh[$i]) -or ($at[$i] -ne $at[$i])) { continue }
        $a = AlphaOf $wh[$i] $v[$i]
        if ($a -eq 0.2) { $c2++ } elseif ($a -eq 0.3) { $c3++ } else { $c5++ }
        if ($sH -ne $sH) { $sH = $at[$i] }
        if ($sW -ne $sW) { $sW = $wh[$i] }
        $sH = $sH + $a * (W ($at[$i] - $sH))
        $sW = $sW + $a * ($wh[$i] - $sW)
        $rH.Add($at[$i]); $fH.Add($sH); $rW.Add($wh[$i]); $fW.Add($sW)
        $dH.Add((W ($sH - $at[$i]))); $dW.Add($sW - $wh[$i])
    }
    $tot = [math]::Max(1, $c2 + $c3 + $c5)
    '     Staffel aktiv:  80/20 {0,5:N1}%   70/30 {1,5:N1}%   50/50 {2,5:N1}%   (n={3})' -f (100.0 * $c2 / $tot), (100.0 * $c3 / $tot), (100.0 * $c5 / $tot), $tot
    '     HEADING     roh: Rausch-sigma {0,6:N3} Grad                 |  gestaffelt: {1,6:N3} Grad  (Faktor {2,5:N2})   Phase {3,3} Frames = {4,5:N0} ms   mittl. Abweichung {5,6:N3} Grad' -f (Jit $rH $true), (Jit $fH $true), ((Jit $rH $true) / (Jit $fH $true)), (LagK $rH $fH), (100.0 * (LagK $rH $fH)), (Rms $dH)
    '     LENKWINKEL  roh: Rausch-sigma {0,6:N3} Grad                 |  gestaffelt: {1,6:N3} Grad  (Faktor {2,5:N2})   Phase {3,3} Frames = {4,5:N0} ms   mittl. Abweichung {5,6:N3} Grad' -f (Jit $rW $false), (Jit $fW $false), ((Jit $rW $false) / (Jit $fW $false)), (LagK $rW $fW), (100.0 * (LagK $rW $fW)), (Rms $dW)
    $vM = 0.0; foreach ($x in $v) { if ($x -eq $x) { $vM += $x } }; $vM = $vM / $n
    '     Wirkung als Gierraten-Rauschen (v/L * sigma):  roh {0,5:N3} Grad/s   ->   gestaffelt {1,5:N3} Grad/s' -f (($vM / $L) * (Jit $rW $false) * $DEG), (($vM / $L) * (Jit $fW $false) * $DEG)

    # ---- Teil 3: Ueberbrueckung mit dem gestaffelt gefilterten Lenkwinkel ----
    $gN = New-Object System.Collections.Generic.List[double]
    $eRaw = New-Object System.Collections.Generic.List[double]
    $eStg = New-Object System.Collections.Generic.List[double]
    $eHold = New-Object System.Collections.Generic.List[double]
    $real = New-Object System.Collections.Generic.List[double]
    $i = 1
    while ($i -lt ($n - 1)) {
        $goodBefore = ($aq[$i - 1] -eq 1) -and ($sd[$i - 1] -le 1.2) -and ($at[$i - 1] -eq $at[$i - 1])
        $bad = (($aq[$i] -ne 1) -or ($sd[$i] -gt 1.5))
        if ($goodBefore -and $bad -and ($v[$i] -eq $v[$i]) -and ($v[$i] -gt 0.8) -and ($at[$i] -eq $at[$i])) {
            $psi0 = $at[$i - 1]
            $pRaw = $psi0; $pStg = $psi0; $pHold = $psi0
            $whHold = $wh[$i]; $sStg = $wh[$i]
            $dur = 0.0
            $j = $i
            while (($j -lt $n) -and (($aq[$j] -ne 1) -or ($sd[$j] -gt 1.2))) {
                if (($v[$j] -eq $v[$j]) -and ($wh[$j] -eq $wh[$j])) {
                    $dt = ($t[$j] - $t[$j - 1]) / 1000.0
                    if (($dt -gt 0.005) -and ($dt -lt 0.5)) {
                        $a2 = AlphaOf $wh[$j] $v[$j]
                        $sStg = $sStg + $a2 * ($wh[$j] - $sStg)
                        $k = $v[$j] / $L * $dt * $DEG
                        $pRaw += $k * [math]::Tan($wh[$j] * $RAD)
                        $pStg += $k * [math]::Tan($sStg * $RAD)
                        $pHold += $k * [math]::Tan($whHold * $RAD)
                        $dur += $dt
                    }
                }
                $j++
            }
            if (($j -lt $n) -and ($dur -gt 1.0) -and ($at[$j] -eq $at[$j])) {
                if ($dur -gt 8.0) { $dur = 8.0 }
                $gN.Add($dur)
                $eRaw.Add([math]::Abs((W ($pRaw - $at[$j]))))
                $eStg.Add([math]::Abs((W ($pStg - $at[$j]))))
                $eHold.Add([math]::Abs((W ($pHold - $at[$j]))))
                $real.Add([math]::Abs((W ($at[$j] - $psi0))))
            }
            $i = $j
        }
        $i++
    }
    if ($gN.Count -gt 0) {
        '     UEBERBRUECKUNG mit gestaffelt gefiltertem Lenkwinkel: n={0} Luecken, Dauer p50 {1:N1}s max {2:N1}s, reale Drehung p50 {3:N2} Grad' -f $gN.Count, (Pk $gN 0.5), (Pk $gN 1.0), (Pk $real 0.5)
        '        Fehler am Lueckenende (Grad):  roh p50 {0,6:N2} p90 {1,6:N2}   |   GESTAFFELT p50 {2,6:N2} p90 {3,6:N2}   |   gehalten p50 {4,6:N2} p90 {5,6:N2}' -f `
            (Pk $eRaw 0.5), (Pk $eRaw 0.9), (Pk $eStg 0.5), (Pk $eStg 0.9), (Pk $eHold 0.5), (Pk $eHold 0.9)
    } else { '     UEBERBRUECKUNG: keine auswertbaren Luecken' }
}
