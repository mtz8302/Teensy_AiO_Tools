param([string]$Match = '2026-10-07')
# _vbins.ps1 (2026-10-07): alles geschwindigkeitsgebinnt - der Betreiber optimiert
# 0,1...2,5 m/s, Schwerpunkt 1,5...2 m/s. Je Bin: Fehler von psi und von az gegen die
# FAHRTRICHTUNG (Spalte 62), psi-Bias (psi-att+mount), Zittern (|d az_out|),
# Positionsschritt und rev-Zaehler.
# Spalten: 1 lat, 2 lon, 3 v, 5 att, 11 psi, 21 mount, 36 rev, 47 roll_bridge,
#          48 az_out, 56 wq, 62 travel, 91 att_q
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function Pk($lst, [double]$p) { if ($null -eq $lst) { return [double]::NaN }; $arr = $lst.ToArray(); if ($arr.Count -eq 0) { return [double]::NaN }; [Array]::Sort($arr); return $arr[[int][math]::Floor($p * ($arr.Count - 1))] }

$edges = @(0.1, 0.5, 1.0, 1.5, 2.0, 2.5, 99.0)
$lbl = @('0,1-0,5', '0,5-1,0', '1,0-1,5', '1,5-2,0', '2,0-2,5', '>2,5')
$nb = $edges.Count - 1
$bPsi = New-Object System.Collections.ArrayList; $bAz = New-Object System.Collections.ArrayList; $bBia = @(); $bJit = @(); $bStp = @(); $bN = @(); $bRev = @(); $bWq = @()
for ($z = 0; $z -lt $nb; $z++) {
    $bPsi += (New-Object System.Collections.Generic.List[double]); $bAz += (New-Object System.Collections.Generic.List[double])
    $bBia += (New-Object System.Collections.Generic.List[double]); $bJit += (New-Object System.Collections.Generic.List[double])
    $bStp += (New-Object System.Collections.Generic.List[double]); $bN += 0; $bRev += 0
    $bWq += (New-Object System.Collections.Generic.List[double])
}
foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) { $p = $m.Groups['r'].Value.Split(','); if ($p.Count -ge 100) { $rows.Add($p) } }
    $cnt = $rows.Count
    if ($cnt -lt 60) { continue }
    $paz = [double]::NaN; $pla = [double]::NaN; $plo = [double]::NaN; $pts = [double]::NaN
    for ($i = 0; $i -lt $cnt; $i++) {
        $r = $rows[$i]
        $v = N $r[3]; $at = N $r[5]; $ps = N $r[11]; $tr = N $r[62]; $az = N $r[48]
        $mo = N $r[21]; $sg = N $r[40]; $la = N $r[1]; $lo = N $r[2]; $ts = N $r[0]; $wq = N $r[56]
        if (($v -ne $v) -or ($v -lt 0.1)) { $paz = $az; continue }
        $b = -1
        for ($z = 0; $z -lt $nb; $z++) { if (($v -ge $edges[$z]) -and ($v -lt $edges[$z + 1])) { $b = $z; break } }
        if ($b -lt 0) { $paz = $az; continue }
        $bN[$b]++
        if (('').Trim() -eq '1') { $bRev[$b]++ }
        if (($tr -gt 0.5) -and ($ps -eq $ps) -and ($tr -eq $tr)) { $bPsi[$b].Add([math]::Abs((W ($ps - $tr)))) }
        if (($tr -gt 0.5) -and ($az -eq $az) -and ($tr -eq $tr) -and ($mo -eq $mo)) { $bAz[$b].Add([math]::Abs((W (($az - $mo) - $tr)))) }
        if (($ps -eq $ps) -and ($at -eq $at) -and ($mo -eq $mo)) { $bBia[$b].Add((W ($ps - $at + $mo))) }
        if (($paz -eq $paz) -and ($az -eq $az)) { $bJit[$b].Add([math]::Abs((W ($az - $paz)))) }
        if (($la -eq $la) -and ($pla -eq $pla) -and ([math]::Abs($la) -gt 1)) {
            $dn = ($la - $pla) * 111320.0; $de = ($lo - $plo) * 111320.0 * [math]::Cos($la * 0.017453292519943295)
            $dt = ($ts - $pts) / 1000.0
            if (($dt -gt 0.02) -and ($dt -lt 0.3)) { $bStp[$b].Add([math]::Sqrt($dn * $dn + $de * $de)) }
        }
        if ($wq -eq $wq) { $bWq[$b].Add($wq) }
        $paz = $az; $pla = $la; $plo = $lo; $pts = $ts
    }
}
''
'Bin        n     psi_p50 psi_p90  az_p50 az_p90   Bias_p50  dAz_p50 dAz_p90  Schritt_p90  rev    wq_p50'
for ($z = 0; $z -lt $nb; $z++) {
    '{0,-10} {1,5} {2,7:N1} {3,7:N1} {4,7:N1} {5,7:N1} {6,9:N1} {7,8:N2} {8,7:N2} {9,10:N3} {10,5} {11,7:N0}' -f $lbl[$z], $bN[$z], (Pk $bPsi[$z] 0.5), (Pk $bPsi[$z] 0.9), (Pk $bAz[$z] 0.5), (Pk $bAz[$z] 0.9), (Pk $bBia[$z] 0.5), (Pk $bJit[$z] 0.5), (Pk $bJit[$z] 0.9), (Pk $bStp[$z] 0.9), $bRev[$z], (Pk $bWq[$z] 0.5)
}
''
'psi/az = |Heading - Fahrtrichtung| in Grad (az mit Montage-Offset), Bias = psi-att+mount (0 = ideal).'
