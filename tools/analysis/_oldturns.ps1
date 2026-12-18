# _oldturns.ps1 - Format-unabhaengige Pruefung der ALTEN Logs:
# Hat der Zustand/die Ausgabe echte Kurven "verschluckt"? Verglichen werden nur
# AENDERUNGEN (Differenzen ueber die Kurve), deshalb spielt der Mount-Offset keine Rolle
# und es funktioniert auch im alten, kuerzeren Spaltenformat (att = 5, psi = 11,
# az_out = 48 nur wenn vorhanden).
param([string[]]$Files = @('2026-10-01 20-18 k turn bäume langsam.txt', '2026-10-01 20-06 kreise k turn bäume brücke.txt', '2026-10-01 17-33 hof 3x Bäume mit v-r k turn autosteer.txt', '2026-09-247 19-22 bach halle.txt', '2026-10-03 16-00 k wende bÄume.txt'))
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
foreach ($fn in $Files) {
    $f = Get-Item -LiteralPath $fn -ErrorAction SilentlyContinue
    if ($null -eq $f) { '  (fehlt) ' + $fn; continue }
    $t = New-Object System.Collections.Generic.List[double]; $at = New-Object System.Collections.Generic.List[double]
    $ps = New-Object System.Collections.Generic.List[double]; $az = New-Object System.Collections.Generic.List[double]
    $hasAz = $true
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 12) { continue }
        $t.Add((N $p[0])); $at.Add((N $p[5])); $ps.Add((N $p[11]))
        if ($p.Count -ge 49) { $az.Add((N $p[48])) } else { $az.Add([double]::NaN); $hasAz = $false }
    }
    $n = $t.Count
    '  {0,-52} n={1,5}  az_out vorhanden: {2}' -f $f.Name, $n, $hasAz
    if ($n -lt 100) { continue }
    $lostP = New-Object System.Collections.Generic.List[double]; $lostA = New-Object System.Collections.Generic.List[double]
    $i = 1; $cnt = 0
    while ($i -lt ($n - 2)) {
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0
        if (($dt -le 0.005) -or ($dt -gt 0.5) -or ($at[$i] -ne $at[$i]) -or ($at[$i - 1] -ne $at[$i - 1])) { $i++; continue }
        if ([math]::Abs((W ($at[$i] - $at[$i - 1]))) / $dt -gt 10.0) {
            $s = $i - 1; $j = $i
            while ($j -lt ($n - 1)) {
                $dt2 = ($t[$j + 1] - $t[$j]) / 1000.0
                if (($dt2 -le 0.005) -or ($dt2 -gt 0.5)) { break }
                if (($at[$j + 1] -ne $at[$j + 1]) -or ($at[$j] -ne $at[$j])) { break }
                if ([math]::Abs((W ($at[$j + 1] - $at[$j]))) / $dt2 -lt 3.0) { break }
                $j++
            }
            $e = [math]::Min($n - 1, $j + 20)
            $tru = W ($at[$e] - $at[$s]); $pu = W ($ps[$e] - $ps[$s])
            if ([math]::Abs($tru) -gt 20.0) {
                $cnt++
                $lostP.Add([math]::Abs((W ($tru - $pu))))
                if ($hasAz -and ($az[$e] -eq $az[$e]) -and ($az[$s] -eq $az[$s])) {
                    $pa = W ($az[$e] - $az[$s]); $lostA.Add([math]::Abs((W ($tru - $pa))))
                    '       t={0,7:N1}s dauer={1,4:N1}s  Lage dreht {2,7:N1}  psi dreht {3,7:N1}  (verloren {4,6:N1})   az_out dreht {5,7:N1}  (verloren {6,6:N1})' -f ($t[$s] / 1000.0), (($t[$e] - $t[$s]) / 1000.0), $tru, $pu, (W ($tru - $pu)), $pa, (W ($tru - $pa))
                } else {
                    '       t={0,7:N1}s dauer={1,4:N1}s  Lage dreht {2,7:N1}  psi dreht {3,7:N1}  (verloren {4,6:N1})' -f ($t[$s] / 1000.0), (($t[$e] - $t[$s]) / 1000.0), $tru, $pu, (W ($tru - $pu))
                }
            }
            $i = $e
        }
        $i++
    }
    '     echte Kurven (>20 Grad): {0}   |Lage - psi| p50 {1,6:N2} max {2,6:N2} Grad{3}' -f $cnt, (Pk $lostP 0.5), (Pk $lostP 1.0), $(if ($lostA.Count -gt 0) { '   |Lage - az_out| p50 ' + ([math]::Round((Pk $lostA 0.5), 2)) + ' max ' + ([math]::Round((Pk $lostA 1.0), 2)) + ' Grad' } else { '' })
}
