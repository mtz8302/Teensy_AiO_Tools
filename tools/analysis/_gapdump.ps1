# _gapdump.ps1 - Was macht der Lenkwinkel WAEHREND der Ausfallluecke?
# Klaert: ist der 14-Grad-Fehler ein VWAS-Bias (dann muss der Bias-Zustand das fixen)
# oder eine echte Lenkbewegung (dann war "gehalten" nur Zufall).
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v2 = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v2)) { return $v2 }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
$L = 2.1; $DEG = 57.29577951308232; $RAD = 0.017453292519943295
$f = Get-ChildItem -File -Filter '2026-10-09 18-44*' | Select-Object -First 1
$t = New-Object System.Collections.Generic.List[double]; $v = New-Object System.Collections.Generic.List[double]
$wh = New-Object System.Collections.Generic.List[double]; $at = New-Object System.Collections.Generic.List[double]
$aq = New-Object System.Collections.Generic.List[double]; $sd = New-Object System.Collections.Generic.List[double]
$pa = New-Object System.Collections.Generic.List[double]
foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
    $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
    $t.Add((N $p[0])); $v.Add((N $p[3])); $wh.Add((N $p[10])); $at.Add((N $p[5])); $aq.Add((N $p[91])); $sd.Add((N $p[89])); $pa.Add((N $p[58]))
}
$n = $t.Count; $i = 1
while ($i -lt ($n - 1)) {
    $gb = ($aq[$i - 1] -eq 1) -and ($sd[$i - 1] -le 1.2)
    $bad = (($aq[$i] -ne 1) -or ($sd[$i] -gt 1.5))
    if ($gb -and $bad -and ($v[$i] -gt 0.8)) {
        $j = $i
        while (($j -lt $n) -and (($aq[$j] -ne 1) -or ($sd[$j] -gt 1.2))) { $j++ }
        $dur = ($t[[math]::Min($j, $n - 1)] - $t[$i - 1]) / 1000.0
        if (($dur -gt 3.0) -and ($j -lt $n)) {
            '  Luecke t={0:N1}s  Dauer {1:N1}s  psi0={2:N2}  Endeatt={3:N2}  reale Drehung={4:N2}  Fehler roh=--- ' -f ($t[$i - 1] / 1000.0), $dur, $at[$i - 1], $at[$j], (W ($at[$j] - $at[$i - 1]))
            '     t      v     wheel   psi_att  attq sd    (Modell roh kumuliert / gehalten)'
            $pRaw = $at[$i - 1]; $pHold = $at[$i - 1]; $whHold = $wh[$i]
            for ($k = $i; $k -lt $j; $k++) {
                if (($v[$k] -eq $v[$k]) -and ($wh[$k] -eq $wh[$k])) {
                    $dt = ($t[$k] - $t[$k - 1]) / 1000.0
                    if (($dt -gt 0.005) -and ($dt -lt 0.5)) {
                        $kk = $v[$k] / $L * $dt * $DEG
                        $pRaw += $kk * [math]::Tan($wh[$k] * $RAD)
                        $pHold += $kk * [math]::Tan($whHold * $RAD)
                    }
                }
                if ((($k - $i) % 8) -eq 0) {
                    '   {0,7:N1} {1,6:N2} {2,8:N2} {3,8:N1} {4,5} {5,5:N1}   rau {6,7:N2}  gehalten {7,7:N2}' -f `
                        ($t[$k] / 1000.0), $v[$k], $wh[$k], $pa[$k], $aq[$k], $sd[$k], (W ($pRaw - $at[$i - 1])), (W ($pHold - $at[$i - 1]))
                }
            }
        }
        $i = $j
    }
    $i++
}
