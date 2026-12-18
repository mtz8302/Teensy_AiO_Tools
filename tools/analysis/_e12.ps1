param([string]$Match = '2026-10-07', [double]$MinV = 0.5, [double]$JumpDeg = 15.0, [double]$RampDegS = 60.0)
# =================================================================================
# _e12.ps1 (2026-10-07) - zwei Entscheidungen OHNE Fahrt, nur aus den Logs.
#  E1: In Epochen, in denen die Attitude per Qualitaet ABGELEHNT wurde (att_q = 0),
#      wird der Fehler von psi (was heute rausgeht) und der Fehler der abgelehnten
#      Attitude gegen die FAHRTRICHTUNG (Spalte 62, aus Positionen - unabhaengig von
#      der Heading-Qualitaet!) gemessen. Ist die Attitude dort besser, lehnt unser
#      Gate zu streng ab -> der Modell-Einfluss ist das Problem.
#      Kontrolle: dieselbe Rechnung in akzeptierten Epochen (att_q = 1).
#  E2: harte psi-Spruenge pro Frame > JumpDeg: Anzahl, Maximum und die Rampe, die
#      eine Begrenzung auf RampDegS braeuchte.
#  Spalten: 3 v, 5 att, 11 psi, 62 travel, 91 att_q
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function Pk($lst, [double]$p) { if ($null -eq $lst) { return [double]::NaN }; $arr = $lst.ToArray(); if ($arr.Count -eq 0) { return [double]::NaN }; [Array]::Sort($arr); return $arr[[int][math]::Floor($p * ($arr.Count - 1))] }

$res = foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) { $p = $m.Groups['r'].Value.Split(','); if ($p.Count -ge 100) { $rows.Add($p) } }
    $n = $rows.Count
    if ($n -lt 60) { continue }
    $psi = New-Object double[] $n; $att = New-Object double[] $n; $trw = New-Object double[] $n
    $atq = New-Object double[] $n; $v = New-Object double[] $n
    $dv = New-Object System.Collections.Generic.List[double]
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]
        $psi[$i] = N $r[11]; $att[$i] = N $r[5]; $trw[$i] = N $r[62]; $atq[$i] = N $r[91]; $v[$i] = N $r[3]
        if (($psi[$i] -eq $psi[$i]) -and ($att[$i] -eq $att[$i])) { $dv.Add((W ($psi[$i] - $att[$i]))) }
    }
    $off = Pk $dv 0.5
    $eP0 = New-Object System.Collections.Generic.List[double]
    $eA0 = New-Object System.Collections.Generic.List[double]
    $eP1 = New-Object System.Collections.Generic.List[double]
    $eA1 = New-Object System.Collections.Generic.List[double]
    for ($i = 0; $i -lt $n; $i++) {
        if (($trw[$i] -gt 0.5) -and ($v[$i] -gt $MinV) -and ($psi[$i] -eq $psi[$i]) -and ($att[$i] -eq $att[$i])) {
            $eP = [math]::Abs((W ($psi[$i] - $trw[$i])))
            $eA = [math]::Abs((W (($att[$i] + $off) - $trw[$i])))
            if ($atq[$i] -eq 1) { $eP1.Add($eP); $eA1.Add($eA) }
            elseif ($atq[$i] -eq 0) { $eP0.Add($eP); $eA0.Add($eA) }
        }
    }
    $nJ = 0; $maxJ = 0.0; $rampS = 0.0
    for ($i = 1; $i -lt $n; $i++) {
        if (($psi[$i] -eq $psi[$i]) -and ($psi[$i - 1] -eq $psi[$i - 1])) {
            $d = [math]::Abs((W ($psi[$i] - $psi[$i - 1])))
            if ($d -gt $JumpDeg) { $nJ++; if ($d -gt $maxJ) { $maxJ = $d }; $rampS += $d / $RampDegS }
        }
    }
    [pscustomobject]@{ F = $f.Name; Off = $off; N0 = $eP0.Count; P0 = (Pk $eP0 0.5); P0r = (Pk $eP0 0.9); A0 = (Pk $eA0 0.5); A0r = (Pk $eA0 0.9); N1 = $eP1.Count; P1 = (Pk $eP1 0.5); A1 = (Pk $eA1 0.5); J = $nJ; JM = $maxJ; RS = $rampS }
}
''
'Offset = Median(psi-att); alle Fehler in Grad gegen die FAHRTRICHTUNG (Spalte 62).'
'{0,-46} {1,7} | {2,6} {3,7} {4,7} {5,7} {6,7} | {7,6} {8,7} {9,7} | {10,5} {11,7} {12,8}' -f 'Log', 'Offset', 'n(deg)', 'psi_p50', 'psi_p90', 'att_p50', 'att_p90', 'n(ok)', 'psi_p50', 'att_p50', 'Spr>15', 'max', 'Rampe_s'
foreach ($r in $res) {
    '{0,-46} {1,7:N1} | {2,6} {3,7:N1} {4,7:N1} {5,7:N1} {6,7:N1} | {7,6} {8,7:N1} {9,7:N1} | {10,5} {11,7:N1} {12,8:N1}' -f $r.F, $r.Off, $r.N0, $r.P0, $r.P0r, $r.A0, $r.A0r, $r.N1, $r.P1, $r.A1, $r.J, $r.JM, $r.RS
}
''
'Lesart: Spalten 3-6 = Epochen mit ABGELEHNTER Attitude (att_q=0): ist att_p50 deutlich kleiner'
'als psi_p50, lehnt das Gate zu streng ab und der Modellanteil ist der Fehler. 7-9 = Kontrolle'
'(att_q=1). 10-12 = harte psi-Spruenge und die Rampe, die eine 60-Grad/s-Begrenzung braeuchte.'
