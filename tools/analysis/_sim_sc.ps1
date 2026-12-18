# _sim_sc.ps1 - S-B (Staffelfilter besser?) und S-C (5-m-Positionskurs) im Kernband.
# S-B: Fehler der Anzeige gegen die WAHRHEIT (Fahrtrichtung) vor/nach dem Staffelfilter.
# S-C: 5-m-Kurs aus Empfaenger-Positionen: Streuung gegen die Lage + Verfuegbarkeit je Band.
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Std($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; $m = $s / $a.Count; $q = 0.0; foreach ($x in $a) { $q += ($x - $m) * ($x - $m) }; return [math]::Sqrt($q / ($a.Count - 1)) }
function Mean($l) { $a = $l.ToArray(); if ($a.Count -lt 5) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; return $s / $a.Count }
function AlphaOf([double]$dw, [double]$vv) { $aw = [math]::Abs($dw); if (($aw -le 4.0) -and ($vv -le 2.0)) { return 0.2 }; if (($aw -le 6.0) -and ($vv -le 3.0)) { return 0.3 }; return 0.5 }
function Jit($l) { $d = New-Object System.Collections.Generic.List[double]; for ($i = 2; $i -lt $l.Count; $i++) { $d.Add((W (($l[$i] - $l[$i - 1]) - ($l[$i - 1] - $l[$i - 2])))) }; return (Std $d) / [math]::Sqrt(6.0) }
$bands = @(@(0.05, 0.28, '0,2-1 km/h'), @(0.28, 0.56, '1-2 km/h'), @(0.56, 0.83, '2-3 km/h'), @(0.83, 1.39, '3-5 km/h'), @(1.39, 1.94, '5-7 km/h'), @(1.94, 2.78, '7-10 km/h'))
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  === {0}' -f $f.Name
    $v2 = New-Object System.Collections.Generic.List[double]; $wh = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]; $tr = New-Object System.Collections.Generic.List[double]
    $aq = New-Object System.Collections.Generic.List[double]; $sd = New-Object System.Collections.Generic.List[double]
    $la = New-Object System.Collections.Generic.List[double]; $lo = New-Object System.Collections.Generic.List[double]
    $fx = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $v2.Add((N $p[3])); $wh.Add((N $p[10])); $at.Add((N $p[5])); $tr.Add((N $p[62]))
        $aq.Add((N $p[91])); $sd.Add((N $p[89])); $la.Add((N $p[98])); $lo.Add((N $p[99])); $fx.Add((N $p[9]))
    }
    $n = $v2.Count; if ($n -lt 100) { continue }

    # ---- S-B ----
    $rawA = New-Object System.Collections.Generic.List[double]; $filtA = New-Object System.Collections.Generic.List[double]
    $trav = New-Object System.Collections.Generic.List[double]
    $s = [double]::NaN
    for ($i = 1; $i -lt $n; $i++) {
        if (($v2[$i] -ne $v2[$i]) -or ($v2[$i] -lt 0.8) -or ($at[$i] -ne $at[$i]) -or ($tr[$i] -ne $tr[$i]) -or ($wh[$i] -ne $wh[$i])) { continue }
        if ($s -ne $s) { $s = $at[$i] }
        $s = $s + (AlphaOf $wh[$i] $v2[$i]) * (W ($at[$i] - $s))
        $rawA.Add($at[$i]); $filtA.Add($s); $trav.Add($tr[$i])
    }
    if ($rawA.Count -gt 20) {
        $mR = 0.0; $mF = 0.0
        for ($k = 0; $k -lt $rawA.Count; $k++) { $mR += (W ($rawA[$k] - $trav[$k])); $mF += (W ($filtA[$k] - $trav[$k])) }
        $mR = $mR / $rawA.Count; $mF = $mF / $filtA.Count
        $dR = New-Object System.Collections.Generic.List[double]; $dF = New-Object System.Collections.Generic.List[double]
        for ($k = 0; $k -lt $rawA.Count; $k++) { $dR.Add([math]::Abs((W ((W ($rawA[$k] - $trav[$k])) - $mR)))); $dF.Add([math]::Abs((W ((W ($filtA[$k] - $trav[$k])) - $mF)))) }
        '     S-B v>=0,8 n={0}:  Rauschen roh {1,6:N3} -> gestaffelt {2,6:N3} (x{3,5:N2})  |  Fehler(zur Fahrtrichtung) roh p50 {4,6:N2} p90 {5,6:N2}  ->  gestaffelt p50 {6,6:N2} p90 {7,6:N2}' -f `
            $rawA.Count, (Jit $rawA), (Jit $filtA), ((Jit $rawA) / (Jit $filtA)), (Pk $dR 0.5), (Pk $dR 0.9), (Pk $dF 0.5), (Pk $dF 0.9)
    }

    # ---- S-C: dynamische Fensterlaenge. Fuer jedes Band und jede Laenge B: Verfuegbarkeit
    #      (innerhalb 2 s Fahrzeit erreichbar) und Streuung des Kurses gegen die Lage. ----
    '     S-C Fenstersweep (Zeitdeckel 2,0 s):  Verfuegbarkeit % / Streuung p50 | p90 gegen Lage'
    $Bs = @(1.0, 2.0, 3.0, 5.0, 10.0)
    foreach ($b in $bands) {
        $line1 = '        {0,-10} ' -f $b[2]
        $line2 = '                   '
        foreach ($B in $Bs) {
            $cnt = 0; $hav = 0; $kOk = 0
            $res = New-Object System.Collections.Generic.List[double]
            $resRaw = New-Object System.Collections.Generic.List[double]
            for ($i = 1; $i -lt $n; $i++) {
                $v = $v2[$i]; if (($v -ne $v) -or ($v -lt $b[0]) -or ($v -ge $b[1])) { continue }
                $cnt++
                if (($la[$i] -ne $la[$i]) -or ($lo[$i] -ne $lo[$i]) -or ($la[$i] -eq 0) -or ($fx[$i] -le 0)) { continue }
                # aeltester Punkt innerhalb 2 s UND >= B entfernt
                $k = -1
                $kMin = [math]::Max(1, $i - 400)
                for ($k2 = $i - 1; $k2 -ge $kMin; $k2--) {
                    if ((($la[$k2] -ne $la[$k2]) -or ($la[$k2] -eq 0)) -or (($lo[$k2] -ne $lo[$k2]))) { continue }
                    if (($i - $k2) -gt 320) { break }   # 32 s = Ringlaenge (300 Fixes)
                    $dy = ($la[$k2] - $la[$i]) * 111320.0
                    $dx = ($lo[$k2] - $lo[$i]) * 111320.0 * [math]::Cos($la[$i] * 0.017453292519943295)
                    if ([math]::Sqrt($dx * $dx + $dy * $dy) -ge $B) { $k = $k2; break }
                }
                if ($k -ge 0) { $kOk++ }
                if (($k -ge 0) -and ($at[$i] -eq $at[$i]) -and ($aq[$i] -eq 1) -and ($sd[$i] -gt 0.0) -and ($sd[$i] -le 1.0)) {
                    $hav++
                    $dyc = ($la[$i] - $la[$k]) * 111320.0
                    $dxc = ($lo[$i] - $lo[$k]) * 111320.0 * [math]::Cos($la[$i] * 0.017453292519943295)
                    $course = [math]::Atan2($dxc, $dyc) * 57.29577951308232
                    $resRaw.Add((W ($at[$i] - $course)))
                }
            }
            if ($resRaw.Count -gt 8) {
                $mo = Mean $resRaw
                foreach ($x in $resRaw) { $res.Add([math]::Abs((W ($x - $mo)))) }
                $line1 += 'B={0,4:N0}m {1,5:N0}%  ' -f $B, (100.0 * $hav / [math]::Max(1, $cnt))
                $line2 += '  {0,4:N2}/{1,4:N2}  ' -f (Pk $res 0.5), (Pk $res 0.9)
            } else {
                $line1 += 'B={0,4:N0}m  {1,4:N0}%/{2,4:N0}% ' -f $B, (100.0 * $kOk / [math]::Max(1, $cnt)), (100.0 * $hav / [math]::Max(1, $cnt))
                $line2 += '  --/--        '
            }
        }
        $line1; $line2
    }
}
