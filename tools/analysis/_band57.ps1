# _band57.ps1 - Hauptarbeitsbereich 5-7 km/h = 1,39-1,94 m/s fein auswerten.
# Frage: WAS begrenzt das Heading in genau diesem Band (Quelle? Lage-Qualitaet? Drift?)
# und wie weit reicht die Positionsanker-Faehigkeit dort physikalisch.
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }

$bands = @(@(1.39, 1.67, '5-6 km/h'), @(1.67, 1.94, '6-7 km/h'), @(1.94, 2.78, '7-10 km/h'))
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  --- {0}' -f $f.Name
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $rows.Add([pscustomobject]@{ v = (N $p[3]); az = (N $p[48]); tr = (N $p[62]); pa = (N $p[58]); sr = '' + $p[14]; aq = (N $p[91]); sd = (N $p[89]); ro = (N $p[6]); rb = (N $p[47]); wq = (N $p[56]) })
    }
    foreach ($b in $bands) {
        $et = New-Object System.Collections.Generic.List[double]; $dr = New-Object System.Collections.Generic.List[double]; $sd = New-Object System.Collections.Generic.List[double]
        $srcC = @{}; $aqC = @{}; $n = 0
        foreach ($r in $rows) {
            if (($r.v -ne $r.v) -or ($r.v -lt $b[0]) -or ($r.v -ge $b[1])) { continue }
            $n++
            if (($r.az -eq $r.az) -and ($r.tr -eq $r.tr)) { $e = [math]::Abs((W ($r.az + 88 - $r.tr))); if ($e -lt 90) { $et.Add($e) } }
            if ($r.pa -eq $r.pa) { $dr.Add([math]::Abs((W $r.pa))) }
            if ($r.sd -eq $r.sd) { $sd.Add($r.sd) }
            $k = $r.sr; if (-not $srcC.ContainsKey($k)) { $srcC[$k] = 0 }; $srcC[$k]++
            $k2 = '' + $r.aq; if (-not $aqC.ContainsKey($k2)) { $aqC[$k2] = 0 }; $aqC[$k2]++
        }
        if ($n -eq 0) { continue }
        '     {0,-10} n={1,5}  errTrack p50 {2,5:N2} p90 {3,6:N2}  |  psiDrift p50 {4,5:N2} p90 {5,6:N2}  |  uni_hdgsd p50 {6,5:N2} p90 {7,5:N2}' -f $b[2], $n, (Pk $et 0.5), (Pk $et 0.9), (Pk $dr 0.5), (Pk $dr 0.9), (Pk $sd 0.5), (Pk $sd 0.9)
        '                Quellen: {0}' -f (($srcC.GetEnumerator() | Sort-Object { -$_.Value } | ForEach-Object { "$($_.Key)={0:N0}%" -f (100.0 * $_.Value / $n) }) -join ' ')
        '                att_q:   {0}' -f (($aqC.GetEnumerator() | Sort-Object { -$_.Value } | ForEach-Object { "$($_.Key)={0:N0}%" -f (100.0 * $_.Value / $n) }) -join ' ')
        # Fehler getrennt nach Quelle und Lage-Qualitaet (was dominiert?)
        foreach ($grp in @(@('src=att', 'att'), @('src=cog', 'cog'), @('src=deadreck', 'deadreck'), @('src=proj', 'proj'))) {
            $g = New-Object System.Collections.Generic.List[double]
            foreach ($r in $rows) {
                if (($r.v -ne $r.v) -or ($r.v -lt $b[0]) -or ($r.v -ge $b[1])) { continue }
                if ($r.sr -ne $grp[1]) { continue }
                if (($r.az -eq $r.az) -and ($r.tr -eq $r.tr)) { $e = [math]::Abs((W ($r.az + 88 - $r.tr))); if ($e -lt 90) { $g.Add($e) } }
            }
            if ($g.Count -gt 5) { '                  {0,-14} n={1,5}  err p50 {2,5:N2} p90 {3,6:N2}' -f $grp[0], $g.Count, (Pk $g 0.5), (Pk $g 0.9) }
        }
        foreach ($gq in @(1, 0)) {
            $g = New-Object System.Collections.Generic.List[double]
            foreach ($r in $rows) {
                if (($r.v -ne $r.v) -or ($r.v -lt $b[0]) -or ($r.v -ge $b[1])) { continue }
                if ($r.aq -ne $gq) { continue }
                if (($r.az -eq $r.az) -and ($r.tr -eq $r.tr)) { $e = [math]::Abs((W ($r.az + 88 - $r.tr))); if ($e -lt 90) { $g.Add($e) } }
            }
            if ($g.Count -gt 5) { '                  att_q={0,-9} n={1,5}  err p50 {2,5:N2} p90 {3,6:N2}' -f $gq, $g.Count, (Pk $g 0.5), (Pk $g 0.9) }
        }
    }
    '     Hinweis: Fix-zu-Fix-Basis bei diesem Tempo: 2 m = {0:N1}s, 5 m = {1:N1}s -> 2cm/5m = 0,23 Grad moeglich' -f (2.0 / 1.6), (5.0 / 1.6)
}
