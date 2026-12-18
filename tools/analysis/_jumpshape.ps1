param([string]$Match = '2026-10-06 20', [double]$SigFac = 2.5, [double]$SpeedFac = 1.2, [double]$FloorM = 0.03)
# =================================================================================
# _jumpshape.ps1 (2026-10-06) - FORM der Positionsspruenge: Spike / Stufe / Welle.
#   Fuer jeden Sprung wird die Richtung aus den 10 Fixes VOR dem Sprung genommen und
#   der SEITENVERSATZ der folgenden Fixes relativ zu dieser Linie gerechnet:
#     Spike : |seit| gross bei +1, wieder ~0 ab +2/+3
#     Stufe : |seit| bleibt (gleiches Vorzeichen, gleiche Groesse)
#     Welle : |seit| wechselt das Vorzeichen / schwingt
#   Spalten: 0 t, 3 v, 40 pos_sigma_m, 98 pub_lat, 99 pub_lon
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }

foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $E = New-Object System.Collections.Generic.List[double]
    $Nn = New-Object System.Collections.Generic.List[double]
    $T = New-Object System.Collections.Generic.List[double]
    $V = New-Object System.Collections.Generic.List[double]
    $S = New-Object System.Collections.Generic.List[double]
    $la0 = [double]::NaN; $lo0 = [double]::NaN
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 100) { continue }
        $la = N $p[98]; $lo = N $p[99]
        if (($la -ne $la) -or ($lo -ne $lo) -or ([math]::Abs($la) -lt 1.0)) { continue }
        if ($la0 -ne $la0) { $la0 = $la; $lo0 = $lo }
        $E.Add((($lo - $lo0) * 111320.0 * [math]::Cos($la * 0.017453292519943295)))
        $Nn.Add((($la - $la0) * 111320.0))
        $T.Add((N $p[0]) / 1000.0); $V.Add((N $p[3])); $S.Add((N $p[40]))
    }
    $k = $E.Count
    if ($k -lt 60) { continue }
    ''; '=' * 100
    ' {0}' -f $f.Name
    '   {0,7} {1,6} {2,5} {3,6} | {4,6} {5,6} {6,6} {7,6} {8,6}   (Seitenversatz rel. Vor-Sprung-Richtung, m)' -f 't_s', 'step', 'v', 'sig', '+1', '+2', '+3', '+6', '+12'
    for ($i = 12; $i -lt ($k - 13); $i++) {
        $dt = $T[$i] - $T[$i - 1]
        if (($dt -lt 0.02) -or ($dt -gt 0.3)) { continue }
        $dx = $E[$i] - $E[$i - 1]; $dy = $Nn[$i] - $Nn[$i - 1]
        $s = [math]::Sqrt($dx * $dx + $dy * $dy)
        if ($S[$i] -ne $S[$i]) { continue }
        $tol = $SigFac * $S[$i] + $SpeedFac * $V[$i] * $dt + $FloorM
        if ($s -le $tol) { continue }
        # Vor-Sprung-Richtung aus i-10 -> i
        $ax = $E[$i] - $E[$i - 10]; $ay = $Nn[$i] - $Nn[$i - 10]
        $al = [math]::Sqrt($ax * $ax + $ay * $ay)
        if ($al -lt 0.05) { continue }
        $ux = $ax / $al; $uy = $ay / $al
        $off = @()
        foreach ($d in @(1, 2, 3, 6, 12)) {
            $j = $i + $d
            $rx = $E[$j] - $E[$i]; $ry = $Nn[$j] - $Nn[$i]
            $off += ($rx * (-$uy) + $ry * $ux)
        }
        '   {0,7:N1} {1,6:N2} {2,5:N1} {3,6:N2} | {4,6:N2} {5,6:N2} {6,6:N2} {7,6:N2} {8,6:N2}' -f $T[$i], $s, $V[$i], $S[$i], $off[0], $off[1], $off[2], $off[3], $off[4]
    }
}
