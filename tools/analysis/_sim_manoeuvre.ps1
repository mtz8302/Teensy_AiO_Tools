# _sim_manoeuvre.ps1 - (b): Manoever-Ausnahme am Ausgangsbegrenzer, Gegenrechnung auf den Logs.
# Echte Kurven aus att (|datt|/dt>10, netto>20). Je Kurve: Spitzenrate Wahrheit/Modell,
# benutzter Deckel (out_lim) und die verlorenen Grad, wenn der Deckel max(5, k*|w_modell|)
# waere. Kostenseite: Frames, in denen das MODELL eine hohe Rate zeigt, waehrend die
# Wahrheit steht (dort oeffnet die Ausnahme ohne Grund - Durchrutsch-Risiko).
param([string]$Filter = '2026-10-1*')
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
$L = 2.1; $DEG = 57.29577951308232; $RAD = 0.017453292519943295
foreach ($f in @(Get-ChildItem -File -Filter $Filter | Sort-Object Name)) {
    '  === {0}' -f $f.Name
    $t = New-Object System.Collections.Generic.List[double]; $v3 = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]; $wh = New-Object System.Collections.Generic.List[double]
    $ol = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $t.Add((N $p[0])); $v3.Add((N $p[3])); $at.Add((N $p[5])); $wh.Add((N $p[10])); $ol.Add((N $p[95]))
    }
    $n = $t.Count; if ($n -lt 100) { continue }
    $lNow = New-Object System.Collections.Generic.List[double]; $lK10 = New-Object System.Collections.Generic.List[double]
    $lK15 = New-Object System.Collections.Generic.List[double]; $pkT = New-Object System.Collections.Generic.List[double]
    $pkM = New-Object System.Collections.Generic.List[double]; $limU = New-Object System.Collections.Generic.List[double]
    $nTurn = 0; $lie = 0; $lieFr = 0
    $i = 2
    while ($i -lt ($n - 1)) {
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0
        if (($dt -le 0.005) -or ($dt -gt 0.5) -or ($at[$i] -ne $at[$i])) { $i++; continue }
        $wTrue = (W ($at[$i] - $at[$i - 1])) / $dt
        $wm = 0.0
        if (($v3[$i] -eq $v3[$i]) -and ($wh[$i] -eq $wh[$i])) { $wm = ($v3[$i] / $L) * [math]::Tan($wh[$i] * $RAD) * $DEG }
        if (([math]::Abs($wm) -gt 15.0) -and ([math]::Abs($wTrue) -lt 3.0)) { $lie++ }
        $lieFr++
        if ([math]::Abs($wTrue) -le 10.0) { $i++; continue }
        $s = $i - 1; $j = $i
        while ($j -lt ($n - 1)) {
            $dt2 = ($t[$j + 1] - $t[$j]) / 1000.0
            if (($dt2 -le 0.005) -or ($dt2 -gt 0.5)) { break }
            if (([math]::Abs((W ($at[$j + 1] - $at[$j]))) / $dt2) -lt 3.0) { break }
            $j++
        }
        $e = [math]::Min($n - 1, $j + 5)
        $tru = W ($at[$e] - $at[$s])
        if ([math]::Abs($tru) -le 20.0) { $i = $e + 1; continue }
        $nTurn++
        $pT = 0.0; $pM = 0.0; $lS = 0.0; $lC = 0
        $p10 = 0.0; $p15 = 0.0
        for ($k = $s + 1; $k -le $e; $k++) {
            $dtk = ($t[$k] - $t[$k - 1]) / 1000.0
            if (($dtk -le 0.005) -or ($dtk -gt 0.5)) { continue }
            $d = (W ($at[$k] - $at[$k - 1])) / $dtk
            if ([math]::Abs($d) -gt $pT) { $pT = [math]::Abs($d) }
            $wk = 0.0
            if (($v3[$k] -eq $v3[$k]) -and ($wh[$k] -eq $wh[$k])) { $wk = ($v3[$k] / $L) * [math]::Tan($wh[$k] * $RAD) * $DEG }
            if ([math]::Abs($wk) -gt $pM) { $pM = [math]::Abs($wk) }
            if (($ol[$k] -eq $ol[$k]) -and ($ol[$k] -gt 0.0)) { $lS += $ol[$k]; $lC++ }
            $step = W ($at[$k] - $at[$k - 1])
            $m10 = [math]::Max(5.0, [math]::Abs($wk)) * $dtk
            $m15 = [math]::Max(7.5, 1.5 * [math]::Abs($wk)) * $dtk
            if ($step -gt $m10) { $p10 += $m10 } elseif ($step -lt (-$m10)) { $p10 -= $m10 } else { $p10 += $step }
            if ($step -gt $m15) { $p15 += $m15 } elseif ($step -lt (-$m15)) { $p15 -= $m15 } else { $p15 += $step }
        }
        $lNow.Add(0.0)
        $lK10.Add([math]::Abs((W ($tru - $p10))))
        $lK15.Add([math]::Abs((W ($tru - $p15))))
        $pkT.Add($pT); $pkM.Add($pM); $limU.Add($lS / [math]::Max(1, $lC))
        $i = $e + 1
    }
    if ($nTurn -gt 0) {
        '     {0} echte Kurven. Spitzenrate: Wahrheit p50 {1,6:N1} | Modell p50 {2,6:N1} | benutzter Deckel p50 {3,6:N1} Grad/s' -f $nTurn, (Pk $pkT 0.5), (Pk $pkM 0.5), (Pk $limU 0.5)
        '     verlorene Grad: mit Ausnahme k=1,0  p50 {0,6:N2} max {1,6:N2}   |   k=1,5  p50 {2,6:N2} max {3,6:N2}   (heute gemessen: p50 2,6 max 151)' -f `
            (Pk $lK10 0.5), (Pk $lK10 1.0), (Pk $lK15 0.5), (Pk $lK15 1.0)
        '     Kostenseite: {0} von {1} Frames ({2:N2}%) zeigt das MODELL >15 Grad/s, waehrend die Wahrheit steht -> dort oeffnet die Ausnahme grundlos' -f $lie, $lieFr, (100.0 * $lie / [math]::Max(1, $lieFr))
    }
}
