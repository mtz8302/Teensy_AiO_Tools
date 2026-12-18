param([string]$Match = '2026-10-07', [double]$MinV = 1.0, [double]$MaxYaw = 2.0)
# _e35.ps1 (2026-10-07): E3 = adaptive Fix-zu-Fix-Basis (nur Geradeaus), E5 = psi-Bias
# (psi-att+mount) und falsche Rueckwaerts (rev=1 trotz Vorwaertsbewegung). Alles offline.
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function Pk($lst, [double]$p) { if ($null -eq $lst) { return [double]::NaN }; $arr = $lst.ToArray(); if ($arr.Count -eq 0) { return [double]::NaN }; [Array]::Sort($arr); return $arr[[int][math]::Floor($p * ($arr.Count - 1))] }

$res = foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) { $p = $m.Groups['r'].Value.Split(','); if ($p.Count -ge 100) { $rows.Add($p) } }
    $cnt = $rows.Count
    if ($cnt -lt 60) { continue }
    $T = New-Object double[] $cnt; $V = New-Object double[] $cnt; $AT = New-Object double[] $cnt
    $PS = New-Object double[] $cnt; $MO = New-Object double[] $cnt; $SG = New-Object double[] $cnt
    $En = New-Object double[] $cnt; $Nn = New-Object double[] $cnt; $Rg = New-Object bool[] $cnt
    $la0 = [double]::NaN; $lo0 = [double]::NaN
    $bias = New-Object System.Collections.Generic.List[double]
    for ($i = 0; $i -lt $cnt; $i++) {
        $r = $rows[$i]
        $T[$i] = N $r[0]; $V[$i] = N $r[3]; $AT[$i] = N $r[5]; $PS[$i] = N $r[11]
        $MO[$i] = N $r[21]; $SG[$i] = N $r[40]
        $Rg[$i] = ($r[36].Trim() -eq '1')
        $la = N $r[1]; $lo = N $r[2]
        if (($la -ne $la) -or ([math]::Abs($la) -lt 1.0)) { $la = $la0; $lo = $lo0 }
        if ($la0 -ne $la0) { $la0 = $la; $lo0 = $lo }
        $En[$i] = (($lo - $lo0) * 111320.0 * [math]::Cos($la * 0.017453292519943295))
        $Nn[$i] = (($la - $la0) * 111320.0)
        if (($PS[$i] -eq $PS[$i]) -and ($AT[$i] -eq $AT[$i]) -and ($MO[$i] -eq $MO[$i])) { $bias.Add((W ($PS[$i] - $AT[$i] + $MO[$i]))) }
    }
    $revCnt = 0; $revFwd = 0
    for ($i = 4; $i -lt ($cnt - 4); $i++) {
        if (-not $Rg[$i]) { continue }
        $revCnt++
        if (($AT[$i] -eq $AT[$i]) -and ($MO[$i] -eq $MO[$i])) {
            $dx = $En[$i + 3] - $En[$i - 3]; $dy = $Nn[$i + 3] - $Nn[$i - 3]
            if (([math]::Sqrt($dx * $dx + $dy * $dy) -gt 0.15) -and ($dx -eq $dx)) {
                $body = ($AT[$i] - $MO[$i]) * 0.017453292519943295
                if (($dx * [math]::Sin($body) + $dy * [math]::Cos($body)) -gt 0) { $revFwd++ }
            }
        }
    }
    $bRows = New-Object System.Collections.Generic.List[object]
    foreach ($Bl in @(2.0, 5.0, 10.0, 20.0)) {
        $j = 1
        $raw = New-Object System.Collections.Generic.List[double]
        $vs = New-Object System.Collections.Generic.List[double]
        $sg = New-Object System.Collections.Generic.List[double]
        for ($i = 0; $i -lt ($cnt - 2); $i++) {
            if ($j -le $i) { $j = $i + 1 }
            while ($j -lt $cnt) {
                $dx = $En[$j] - $En[$i]; $dy = $Nn[$j] - $Nn[$i]
                if ([math]::Sqrt($dx * $dx + $dy * $dy) -ge $Bl) { break }
                $j++
            }
            if ($j -ge $cnt) { break }
            if (($V[$i] -lt $MinV) -or ($AT[$j] -ne $AT[$j]) -or ($AT[$i] -ne $AT[$i])) { continue }
            $dtij = ($T[$j] - $T[$i]) / 1000.0
            if (($dtij -lt 0.1) -or ($dtij -gt 5.0)) { continue }
            if (([math]::Abs((W ($AT[$j] - $AT[$i]))) / $dtij) -gt $MaxYaw) { continue }
            $brg = 57.29577951308232 * [math]::Atan2(($En[$j] - $En[$i]), ($Nn[$j] - $Nn[$i]))
            $raw.Add((W ($brg - $AT[$i])))
            $vs.Add($V[$i])
            if ($SG[$i] -eq $SG[$i]) { $sg.Add($SG[$i]) }
        }
        $medOff = (Pk $raw 0.5)
        $ee = New-Object System.Collections.Generic.List[double]
        $ra = $raw.ToArray()
        for ($z = 0; $z -lt $ra.Count; $z++) { $ee.Add([math]::Abs((W ($ra[$z] - $medOff)))) }
        $vmed = (Pk $vs 0.5)
        $lat = [double]::NaN
        if ($vmed -gt 0.1) { $lat = $Bl / $vmed }
        $bRows.Add([pscustomobject]@{ B = $Bl; n = $ee.Count; e50 = (Pk $ee 0.5); e90 = (Pk $ee 0.9); v = $vmed; lat = $lat; sg = (Pk $sg 0.5) })
    }
    [pscustomobject]@{ F = $f.Name; Bias = (Pk $bias 0.5); Bias10 = (Pk $bias 0.1); Bias90 = (Pk $bias 0.9); Rev = $revCnt; RevFwd = $revFwd; B = $bRows }
}
''
'=== E5a: psi-Bias (psi - att + mount) in Grad ===    === E5b: rev=1 ==='
foreach ($r in $res) { '{0,-46} Bias p10 {1,6:N1} p50 {2,6:N1} p90 {3,6:N1} | rev=1: {4,4}  davon VORWAERTS (also falsch): {5,4}' -f $r.F, $r.Bias10, $r.Bias, $r.Bias90, $r.Rev, $r.RevFwd }
''
'=== E3: Fix-zu-Fix-Kurs, nur Geradeaus (Attitude-Drehrate < MaxYaw Grad/s) ==='
foreach ($r in $res) {
    '  {0}' -f $r.F
    '     {0,5} {1,6} {2,8} {3,8} {4,6} {5,7} {6,7}' -f 'B_m', 'n', 'err_p50', 'err_p90', 'v_med', 'Latenz', 'sigma'
    foreach ($b in $r.B) { '     {0,5:N0} {1,6} {2,8:N2} {3,8:N2} {4,6:N1} {5,7:N1} {6,7:N3}' -f $b.B, $b.n, $b.e50, $b.e90, $b.v, $b.lat, $b.sg }
}
