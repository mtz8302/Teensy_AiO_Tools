# _sim_yaw.ps1 - Sim 1: |w_pos-w_model| (Schranken). Sim 2: Tragefaehigkeit echter Luecken.
# 0 t, 3 v, 5 att, 10 wheel, 89 sd, 91 aq, 98/99 lat/lon. L=2.1 m.
param([int]$PosSrc = 98)
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
$L = 2.1; $DEG = 57.29577951308232; $RAD = 0.017453292519943295
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  === {0}' -f $f.Name
    $t = New-Object System.Collections.Generic.List[double]; $v3 = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]; $wh = New-Object System.Collections.Generic.List[double]
    $aq = New-Object System.Collections.Generic.List[double]; $sd = New-Object System.Collections.Generic.List[double]
    $la = New-Object System.Collections.Generic.List[double]; $lo = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $t.Add((N $p[0])); $v3.Add((N $p[3])); $at.Add((N $p[5])); $wh.Add((N $p[10]))
        $aq.Add((N $p[91])); $sd.Add((N $p[89])); $la.Add((N $p[$PosSrc])); $lo.Add((N $p[$PosSrc + 1]))
    }
    $n = $t.Count; if ($n -lt 100) { continue }
    function Cour($i, [double]$Bw) {
        if (($la[$i] -ne $la[$i]) -or ($la[$i] -eq 0)) { return [double]::NaN }
        $kMin = $i - 320; if ($kMin -lt 1) { $kMin = 1 }
        $k = -1
        for ($k2 = $i - 1; $k2 -ge $kMin; $k2--) {
            if (($la[$k2] -ne $la[$k2]) -or ($la[$k2] -eq 0)) { continue }
            $dy = ($la[$k2] - $la[$i]) * 111320.0
            $dx = ($lo[$k2] - $lo[$i]) * 111320.0 * [math]::Cos($la[$i] * $RAD)
            if ([math]::Sqrt($dx * $dx + $dy * $dy) -ge $Bw) { $k = $k2; break }
        }
        if ($k -lt 1) { return [double]::NaN }
        $dyc = ($la[$i] - $la[$k]) * 111320.0
        $dxc = ($lo[$i] - $lo[$k]) * 111320.0 * [math]::Cos($la[$i] * $RAD)
        $c = [math]::Atan2($dxc, $dyc) * $DEG
        if ($wh[$i] -eq $wh[$i]) { $c = $c + ($Bw * [math]::Tan($wh[$i] * $RAD) / (2.0 * $L)) * $DEG }
        return $c
    }
    '     SIM 1 (Lage vertraut, v 0.3-2.8): |w_pos - w_model|'
    foreach ($Bw in @(1.0, 2.0, 5.0)) {
        $d = New-Object System.Collections.Generic.List[double]
        for ($i = 60; $i -lt $n; $i++) {
            $vv = $v3[$i]
            if (($vv -ne $vv) -or ($vv -lt 0.3) -or ($vv -gt 2.8)) { continue }
            if (($aq[$i] -ne 1) -or ($sd[$i] -le 0.05) -or ($sd[$i] -gt 1.0)) { continue }
            if (($wh[$i] -ne $wh[$i]) -or ($at[$i] -ne $at[$i])) { continue }
            $c1 = Cour $i $Bw; if ($c1 -ne $c1) { continue }
            $c0 = Cour ($i - 5) $Bw; if ($c0 -ne $c0) { continue }
            $dt = ($t[$i] - $t[$i - 5]) / 1000.0; if (($dt -le 0.1) -or ($dt -gt 3.0)) { continue }
            $wp = (W ($c1 - $c0)) / $dt
            $wm = ($vv / $L) * [math]::Tan($wh[$i] * $RAD) * $DEG
            if ([math]::Abs($wp) -lt 60) { $d.Add([math]::Abs($wp - $wm)) }
        }
        if ($d.Count -gt 20) { '        B={0,3:N0}m  n={1,5}   |dW| p50 {2,6:N2}  p90 {3,6:N2} Grad/s' -f $Bw, $d.Count, (Pk $d 0.5), (Pk $d 0.9) }
    }
    $gD = New-Object System.Collections.Generic.List[double]; $gM = New-Object System.Collections.Generic.List[double]
    $gP = New-Object System.Collections.Generic.List[double]; $gVal = New-Object System.Collections.Generic.List[double]
    $i = 2
    while ($i -lt ($n - 1)) {
        $gStart = ($aq[$i - 1] -eq 1) -and ($sd[$i - 1] -le 1.2)
        $bad = (($aq[$i] -ne 1) -or ($sd[$i] -gt 1.5))
        if ($gStart -and $bad -and ($v3[$i] -eq $v3[$i]) -and ($v3[$i] -gt 0.8) -and ($at[$i] -eq $at[$i])) {
            $pM = $at[$i - 1]; $pP = $at[$i - 1]; $pB = $at[$i - 1]; $dur = 0.0; $j = $i
            while (($j -lt $n) -and (($aq[$j] -ne 1) -or ($sd[$j] -gt 1.2))) {
                $dt2 = ($t[$j] - $t[$j - 1]) / 1000.0
                if (($dt2 -gt 0.005) -and ($dt2 -lt 0.5) -and ($v3[$j] -eq $v3[$j]) -and ($wh[$j] -eq $wh[$j])) {
                    $wm = ($v3[$j] / $L) * [math]::Tan($wh[$j] * $RAD) * $DEG
                    $cp2 = Cour $j 5.0; $cp1 = Cour ($j - 5) 5.0; $wp = [double]::NaN
                    if (($cp2 -eq $cp2) -and ($cp1 -eq $cp1)) {
                        $dts = ($t[$j] - $t[$j - 5]) / 1000.0
                        if (($dts -gt 0.1) -and ($dts -lt 3.0)) { $wp = (W ($cp2 - $cp1)) / $dts }
                    }
                    $use = $wm
                    if ($wp -eq $wp) { if ([math]::Abs($wp - $wm) -le 0.2) { $use = 0.3 * $wm + 0.7 * $wp } else { $use = $wp } }
                    $pM += $wm * $dt2; $pP += $wp * $dt2; $pB += $use * $dt2; $dur += $dt2
                }
                $j++
            }
            if (($j -lt $n) -and ($dur -gt 1.0) -and ($at[$j] -eq $at[$j])) {
                $gD.Add($dur); $gM.Add([math]::Abs((W ($pM - $at[$j])))); $gP.Add([math]::Abs((W ($pP - $at[$j])))); $gVal.Add([math]::Abs((W ($pB - $at[$j]))))
            }
            $i = $j
        }
        $i++
    }
    if ($gD.Count -gt 0) {
        '     SIM 2  {0} Luecken, Dauer p50 {1:N1}s max {2:N1}s' -f $gD.Count, (Pk $gD 0.5), (Pk $gD 1.0)
        '        Fehler Modell p50 {0,7:N2} p90 {1,7:N2}  |  Pos-Kurs p50 {2,7:N2} p90 {3,7:N2}  |  validiert p50 {4,7:N2} p90 {5,7:N2} Grad' -f (Pk $gM 0.5), (Pk $gM 0.9), (Pk $gP 0.5), (Pk $gP 0.9), (Pk $gVal 0.5), (Pk $gVal 0.9)
    } else { '     SIM 2: keine auswertbaren Luecken' }
}
