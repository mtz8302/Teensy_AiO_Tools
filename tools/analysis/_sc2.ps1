# _sc2.ps1 - S-C minimal und frisch: Verfuegbarkeit + Streuung des 5-m-Positionskurses.
# Bewusst OHNE fixQ-/Trust-Tore (die waren der Fehler im alten Sweep). Nur:
#   Band aus v (col 3), Position aus 98/99, Lage aus 5, Qualitaet 89/91 nur fuer die Referenz.
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Mean($l) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; return $s / $a.Count }
$bands = @(@(0.05, 0.28, '0,2-1'), @(0.28, 0.56, '1-2'), @(0.56, 0.83, '2-3'), @(0.83, 1.39, '3-5'), @(1.39, 1.94, '5-7'), @(1.94, 2.78, '7-10'))
$Bs = @(1.0, 2.0, 3.0, 5.0, 10.0)
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  === {0}' -f $f.Name
    $v3 = New-Object System.Collections.Generic.List[double]; $at = New-Object System.Collections.Generic.List[double]
    $la = New-Object System.Collections.Generic.List[double]; $lo = New-Object System.Collections.Generic.List[double]
    $aq = New-Object System.Collections.Generic.List[double]; $sd = New-Object System.Collections.Generic.List[double]
    $wh = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $v3.Add((N $p[3])); $at.Add((N $p[5])); $la.Add((N $p[98])); $lo.Add((N $p[99])); $aq.Add((N $p[91])); $sd.Add((N $p[89])); $wh.Add((N $p[10]))
    }
    $n = $v3.Count; if ($n -lt 100) { continue }
    foreach ($bd in $bands) {
        $line1 = '     {0,6} km/h  ' -f $bd[2]
        $line2 = '                   '
        foreach ($B in $Bs) {
            $cnt = 0; $found = 0
            $res = New-Object System.Collections.Generic.List[double]
            $resRaw = New-Object System.Collections.Generic.List[double]
            $resCp = New-Object System.Collections.Generic.List[double]
            $resCm = New-Object System.Collections.Generic.List[double]
            $resCp2 = New-Object System.Collections.Generic.List[double]
            $resCm2 = New-Object System.Collections.Generic.List[double]
            for ($i = 1; $i -lt $n; $i++) {
                $vv = $v3[$i]
                if (($vv -ne $vv) -or ($vv -lt $bd[0]) -or ($vv -ge $bd[1])) { continue }
                $cnt++
                if (($la[$i] -ne $la[$i]) -or ($la[$i] -eq 0) -or ($lo[$i] -ne $lo[$i]) -or ($lo[$i] -eq 0)) { continue }
                $k = -1
                $kMin = $i - 320; if ($kMin -lt 1) { $kMin = 1 }
                for ($k2 = $i - 1; $k2 -ge $kMin; $k2--) {
                    if (($la[$k2] -ne $la[$k2]) -or ($la[$k2] -eq 0) -or ($lo[$k2] -ne $lo[$k2])) { continue }
                    $dy = ($la[$k2] - $la[$i]) * 111320.0
                    $dx = ($lo[$k2] - $lo[$i]) * 111320.0 * [math]::Cos($la[$i] * 0.017453292519943295)
                    if ([math]::Sqrt($dx * $dx + $dy * $dy) -ge $B) { $k = $k2; break }
                }
                if ($k -gt 0) {
                    $found++
                    if (($at[$i] -eq $at[$i]) -and ($aq[$i] -eq 1) -and ($sd[$i] -gt 0.05) -and ($sd[$i] -le 1.0)) {
                        $dyc = ($la[$i] - $la[$k]) * 111320.0
                        $dxc = ($lo[$i] - $lo[$k]) * 111320.0 * [math]::Cos($la[$i] * 0.017453292519943295)
                        $crs = [math]::Atan2($dxc, $dyc) * 57.29577951308232
                        $cor = ($B * [math]::Tan($wh[$i] * 0.017453292519943295) / (2.0 * 2.1)) * 57.29577951308232
                        $resRaw.Add((W ($at[$i] - $crs)))
                        $resCp.Add((W ($at[$i] - ($crs + $cor))))
                        $resCm.Add((W ($at[$i] - ($crs - $cor))))
                    }
                }
            }
            $pct = 100.0 * $found / [math]::Max(1, $cnt)
            if ($resRaw.Count -gt 8) {
                $mo = Mean $resRaw
                $mp = Mean $resCp
                $mm = Mean $resCm
                foreach ($x in $resRaw) { $res.Add([math]::Abs((W ($x - $mo)))) }
                foreach ($x in $resCp) { $resCp2.Add([math]::Abs((W ($x - $mp)))) }
                foreach ($x in $resCm) { $resCm2.Add([math]::Abs((W ($x - $mm)))) }
                $line1 += 'B={0,4:N0}m {1,4:N0}% ' -f $B, $pct
                $line2 += '   roh {0,4:N2}/{1,4:N2} +k {2,4:N2}/{3,4:N2} -k {4,4:N2}/{5,4:N2}' -f (Pk $res 0.5), (Pk $res 0.9), (Pk $resCp2 0.5), (Pk $resCp2 0.9), (Pk $resCm2 0.5), (Pk $resCm2 0.9)
            } else {
                $line1 += 'B={0,4:N0}m {1,4:N0}% ' -f $B, $pct
                $line2 += '     n/a    '
            }
        }
        $line1; $line2
    }
}
