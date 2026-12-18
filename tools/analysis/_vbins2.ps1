param([string]$Match = '2026-10-07')
# _vbins2.ps1 (2026-10-07): geschwindigkeitsgebinnte Fehleruebersicht, ein Parse-Durchlauf.
# Spalten: 0 t, 1 lat, 2 lon, 3 v, 5 att, 11 psi, 21 mount, 36 rev, 40 sigma,
#          48 az_out, 56 wq, 62 travel
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(("" + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function Pk($lst, [double]$p) { if ($null -eq $lst) { return [double]::NaN }; $arr = $lst.ToArray(); if ($arr.Count -eq 0) { return [double]::NaN }; [Array]::Sort($arr); return $arr[[int][math]::Floor($p * ($arr.Count - 1))] }

$buf = New-Object System.Collections.Generic.List[object]
foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 100) { continue }
        $buf.Add([pscustomobject]@{ v = (N $p[3]); at = (N $p[5]); ps = (N $p[11]); mo = (N $p[21]); rv = ("" + $p[36]).Trim(); sg = (N $p[40]); az = (N $p[48]); wq = (N $p[56]); tr = (N $p[62]); la = (N $p[1]); lo = (N $p[2]); ts = (N $p[0]) })
    }
}
$edges = @(0.1, 0.5, 1.0, 1.5, 2.0, 2.5, 99.0)
$lbl = @('0,1-0,5', '0,5-1,0', '1,0-1,5', '1,5-2,0', '2,0-2,5', '>2,5')
''
'Bin        n    psi_p50 psi_p90  az_p50 az_p90  Bias_p50 dAz_p50 dAz_p90 Schritt90   rev  wq_p50'
for ($z = 0; $z -lt 6; $z++) {
    $v0 = $edges[$z]; $v1 = $edges[$z + 1]
    $lPsi = New-Object System.Collections.Generic.List[double]
    $lAz = New-Object System.Collections.Generic.List[double]
    $lBia = New-Object System.Collections.Generic.List[double]
    $lJit = New-Object System.Collections.Generic.List[double]
    $lStp = New-Object System.Collections.Generic.List[double]
    $lWq = New-Object System.Collections.Generic.List[double]
    $n = 0; $nRev = 0
    for ($i = 0; $i -lt $buf.Count; $i++) {
        $r = $buf[$i]
        if (($r.v -ne $r.v) -or ($r.v -lt $v0) -or ($r.v -ge $v1)) { continue }
        $n++
        if ($r.rv -eq '1') { $nRev++ }
        if (($r.tr -gt 0.5) -and ($r.ps -eq $r.ps)) { $lPsi.Add([math]::Abs((W ($r.ps - $r.tr)))) }
        if (($r.tr -gt 0.5) -and ($r.az -eq $r.az) -and ($r.mo -eq $r.mo)) { $lAz.Add([math]::Abs((W (($r.az - $r.mo) - $r.tr)))) }
        if (($r.ps -eq $r.ps) -and ($r.at -eq $r.at) -and ($r.mo -eq $r.mo)) { $lBia.Add((W ($r.ps - $r.at + $r.mo))) }
        if ($r.wq -eq $r.wq) { $lWq.Add($r.wq) }
        if ($i -gt 0) {
            $q = $buf[$i - 1]
            if (($r.az -eq $r.az) -and ($q.az -eq $q.az)) { $lJit.Add([math]::Abs((W ($r.az - $q.az)))) }
            if (($r.la -eq $r.la) -and ($q.la -eq $q.la) -and ([math]::Abs($r.la) -gt 1)) {
                $dt = ($r.ts - $q.ts) / 1000.0
                if (($dt -gt 0.02) -and ($dt -lt 0.3)) {
                    $dn = ($r.la - $q.la) * 111320.0
                    $de = ($r.lo - $q.lo) * 111320.0 * [math]::Cos($r.la * 0.017453292519943295)
                    $lStp.Add([math]::Sqrt($dn * $dn + $de * $de))
                }
            }
        }
    }
    '{0,-10} {1,5} {2,7:N1} {3,7:N1} {4,7:N1} {5,7:N1} {6,9:N1} {7,8:N2} {8,7:N2} {9,10:N3} {10,5} {11,7:N0}' -f $lbl[$z], $n, (Pk $lPsi 0.5), (Pk $lPsi 0.9), (Pk $lAz 0.5), (Pk $lAz 0.9), (Pk $lBia 0.5), (Pk $lJit 0.5), (Pk $lJit 0.9), (Pk $lStp 0.9), $nRev, (Pk $lWq 0.5)
}
''
'psi/az = |Heading - Fahrtrichtung| Grad (az mit Montage-Offset), Bias = psi-att+mount (0 = ideal).'
