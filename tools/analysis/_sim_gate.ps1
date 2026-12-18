# _sim_gate.ps1 - Spike-Tor (Median-3, nur bei Schritt >1 Grad) + Staffel-alpha 0.2/0.1
# auf der ECHTEN publizierten Reihe (az_out, col 48). Wahrheit = travel (col 62), selbstkalibriert.
param([string]$Filter = '2026-10-10 15*')
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Mean($l) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; return $s / $a.Count }
foreach ($f in @(Get-ChildItem -File -Filter $Filter | Sort-Object Name)) {
    '=== {0}' -f $f.Name
    $t = New-Object System.Collections.Generic.List[double]; $v3 = New-Object System.Collections.Generic.List[double]
    $wh = New-Object System.Collections.Generic.List[double]; $az = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]; $tr = New-Object System.Collections.Generic.List[double]
    $yr = New-Object System.Collections.Generic.List[double]; $aq = New-Object System.Collections.Generic.List[double]
    $sd = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $t.Add((N $p[0])); $v3.Add((N $p[3])); $wh.Add((N $p[10])); $az.Add((N $p[48]))
        $at.Add((N $p[5])); $tr.Add((N $p[62])); $yr.Add((N $p[55])); $aq.Add((N $p[91])); $sd.Add((N $p[89]))
    }
    $n = $t.Count; if ($n -lt 200) { continue }
    # Offset (az gegen travel) aus geraden, sauberen Epochen
    $offL = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $n; $i++) {
        if (($v3[$i] -ne $v3[$i]) -or ($v3[$i] -lt 0.8) -or ($az[$i] -ne $az[$i]) -or ($tr[$i] -ne $tr[$i])) { continue }
        if (($aq[$i] -ne 1) -or ($sd[$i] -le 0.05) -or ($sd[$i] -gt 1.0)) { continue }
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0; if (($dt -le 0.005) -or ($dt -gt 0.5)) { continue }
        if (([math]::Abs((W ($az[$i] - $az[$i - 1])))) / $dt -gt 3.0) { continue }
        $offL.Add((W ($az[$i] - $tr[$i])))
    }
    if ($offL.Count -lt 20) { '     (zu wenig saubere Epochen)'; continue }
    $off = Pk $offL 0.5
    # --- Reihen bauen ---
    $sB = [double]::NaN; $sC2 = [double]::NaN; $sC1 = [double]::NaN
    $win = New-Object System.Collections.Generic.List[double]
    $rA = New-Object System.Collections.Generic.List[double]; $rB = New-Object System.Collections.Generic.List[double]
    $rC2 = New-Object System.Collections.Generic.List[double]; $rC1 = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $n; $i++) {
        if ($az[$i] -ne $az[$i]) { continue }
        if ($sB -ne $sB) { $sB = $az[$i]; $sC2 = $az[$i]; $sC1 = $az[$i] }
        $win.Add($az[$i]); if ($win.Count -gt 3) { $win.RemoveAt(0) }
        $w3 = @($win.ToArray() | Sort-Object); $med3 = $w3[[int][math]::Floor($w3.Count / 2)]
        $step = [math]::Abs((W ($az[$i] - $sB)))
        if ($step -gt 1.0) { $sB = $sB + (W ($med3 - $sB)) } else { $sB = $az[$i] }
        # Staffel-stufen (creep: v<1.5 km/h und |wheel|<5) mit Zeit-Normierung, + Modellraten-Vorhalt
        $creep = ($v3[$i] -eq $v3[$i]) -and ($v3[$i] -lt 0.42) -and ($wh[$i] -eq $wh[$i]) -and ([math]::Abs($wh[$i]) -lt 5.0)
        foreach ($p in @(@(0.2, 'C2'), @(0.1, 'C1'))) {
            $tau = 0.1 * (1.0 - $p[0]) / $p[0]
            $dt = ($t[$i] - $t[$i - 1]) / 1000.0
            if (($dt -le 0.005) -or ($dt -gt 0.5)) { $dt = 0.1 }
            $a = $dt / $tau; if ($a -gt 1.0) { $a = 1.0 }
            if ($creep) { if ($p[1] -eq 'C2') { $sC2 = $sC2 + $a * (W ($sB - $sC2)) } else { $sC1 = $sC1 + $a * (W ($sB - $sC1)) } }
            else { if ($p[1] -eq 'C2') { $sC2 = $sB } else { $sC1 = $sB } }
        }
        $lead2 = 0.0; $lead1 = 0.0
        if ($yr[$i] -eq $yr[$i]) { $lead2 = $yr[$i] * 0.4; $lead1 = $yr[$i] * 0.9 }
        $rA.Add($az[$i]); $rB.Add($sB); $rC2.Add($sC2 + $lead2); $rC1.Add($sC1 + $lead1)
    }
    if ($rA.Count -lt 100) { continue }
    function Rep($nm, $x) {
        $d = New-Object System.Collections.Generic.List[double]; $big = 0; $huge = 0
        for ($k = 1; $k -lt $x.Count; $k++) { $dd = [math]::Abs((W ($x[$k] - $x[$k - 1]))); $d.Add($dd); if ($dd -gt 1.0) { $big++ }; if ($dd -gt 3.0) { $huge++ } }
        $j = New-Object System.Collections.Generic.List[double]
        for ($k = 2; $k -lt $x.Count; $k++) { $j.Add((W (($x[$k] - $x[$k - 1]) - ($x[$k - 1] - $x[$k - 2])))) }
        $ja = $j.ToArray(); $ss = 0.0; foreach ($q in $ja) { $ss += $q }; $mm = $ss / [math]::Max(1, $ja.Count); $qq = 0.0; foreach ($q in $ja) { $qq += ($q - $mm) * ($q - $mm) }
        '     {0,-22} Rausch {1,6:N3} | Schritte >1 Grad {2,5} | >3 Grad {3,5} | max Schritt {4,6:N2} Grad' -f $nm, ([math]::Sqrt($qq / [math]::Max(1, $ja.Count - 1)) / [math]::Sqrt(6.0)), $big, $huge, (Pk $d 1.0)
    }
    '     Referenz (roh) und Varianten:'
    Rep 'roh (Log)' $rA
    Rep 'Spike-Tor Median-3' $rB
    Rep 'Tor + alpha 0.2 (heute)' $rC2
    Rep 'Tor + alpha 0.1 (Vorschlag)' $rC1
}
