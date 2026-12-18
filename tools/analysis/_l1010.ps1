# _l1010.ps1 - STANDARDAUSWERTUNG einer Fahrt (HR-Rohlog). Ersetzt die Tageskopien.
#   powershell -NoProfile -File tools\analysis\_l1010.ps1 -Filter '2026-10-11*.txt'
#   ohne -Filter: das NEUESTE '2026-*.txt' im Projektstamm (eine Pruefung nach jeder Fahrt)
# Ziel: "schraeges heading", "leichte Schraegfahrt", "Positionssprünge bei schlechtem
# Empfang" reproduzieren und den Qualitaetsfeldern zuordnen.
#
# Spalten (im Log selbst verifiziert, HR_HDR, 0-basiert):
#   0 t_ms | 3 v_mps | 4 cog | 5 att_hdg (BODY) | 6 roll_raw | 7 qf | 8 sats | 9 fixQ
#   10 wheel | 11 psi (AOG-Frame) | 14 src | 15 state | 21 mount | 24 baseline_m
#   25 baseline_dev_pct | 40 pos_sigma_m | 47 roll_bridge | 48 az_out (BODY)
#   52 sc_b | 55 yr | 56 wq | 57 hdop | 58 psi_att (psi-Fehler zur Lage!) | 59 innov
#   62 travel (AOG-Frame = att+88) | 65 publim | 73 imu_roll | 75 roll_src
#   89 uni_hdgsd | 91 att_q | 98/99 pub_lat/lon
#
# Kernmessungen:
#   errTrack = |wrap(az_out + 88 - travel)| = Heading gegen Fahrtrichtung = genau das, was
#              AOG als "Traktor steht schraeg zur Spur" zeichnet (kein Offset noetig!)
#   drift    = |psi_att|                    = wie weit psi von der Lage weggelaufen ist
#   rolerr   = |roll_bridge - roll_raw|     = Roll-Ersatz (waehrend schlechtem Empfang)
#   posstep  = Schritt in pub_lat/lon gegen v*dt (Sprungerkennung)

param(
    [string]$Filter = '*',                     # z. B. '2026-10-11*.txt'
    [string]$Root   = (Get-Location).Path
)

$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($lst, [double]$p) { $a = $lst.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($p * ($a.Count - 1))] }
function Rms($lst) { $a = $lst.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x * $x }; return [math]::Sqrt($s / $a.Count) }
function HR($f) { [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)') }

if ($Filter -eq '*') {
    # ohne Argument: das NEUESTE Log im Projektstamm (eine Pruefung nach jeder Fahrt)
    $logs = @(Get-ChildItem -Path $Root -File -Filter '2026-*.txt' | Sort-Object LastWriteTime -Descending | Select-Object -First 1)
} else {
    $logs = @(Get-ChildItem -Path $Root -File -Filter $Filter | Sort-Object Name)
}
if ($logs.Count -eq 0) { throw "kein Log fuer -Filter '$Filter' in $Root" }
'### Logs ({0}): {1}' -f $logs.Count, (($logs | ForEach-Object { $_.Name }) -join ' | ')

'### 1) GESAMTBILD JE LOG (Epochen mit v>0.05 m/s)'
foreach ($f in $logs) {
    $et = New-Object System.Collections.Generic.List[double]
    $dr = New-Object System.Collections.Generic.List[double]
    $n = 0; $bad = 0
    $badEt = New-Object System.Collections.Generic.List[double]
    $goodEt = New-Object System.Collections.Generic.List[double]
    foreach ($m in (HR $f)) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $v = N $p[3]; if (($v -ne $v) -or ($v -le 0.05)) { continue }
        $n++
        $az = N $p[48]; $tr = N $p[62]; $pa = N $p[58]; $aq = N $p[91]; $sd = N $p[89]; $hd = N $p[57]
        if (($az -eq $az) -and ($tr -eq $tr)) {
            $e = [math]::Abs((W ($az + 88 - $tr))); if ($e -lt 90) {
                $et.Add($e)
                if ((($aq -eq 0)) -or (($sd -gt 1.5)) -or (($hd -gt 1.5))) { $bad++; $badEt.Add($e) } else { $goodEt.Add($e) }
            }
        }
        if ($pa -eq $pa) { $dr.Add([math]::Abs((W $pa))) }
    }
    '  {0,-48} n={1,5}  errTrack p50 {2,5:N2} p90 {3,6:N2} | psiDrift p50 {4,5:N2} p90 {5,6:N2} | schlecht {6,5:N1}% -> dort {7,5:N2} / gut {8,5:N2}' -f `
        $f.Name, $n, (Pk $et 0.5), (Pk $et 0.9), (Pk $dr 0.5), (Pk $dr 0.9), (100.0 * $bad / [math]::Max(1, $n)), (Pk $badEt 0.5), (Pk $goodEt 0.5)
}

''
'### 2) GESCHWINDIGKEITSBAENDER (0,2-10 km/h = 0,05-2,8 m/s)'
$bands = @(@(0.05, 0.28, '0,2-1 km/h'), @(0.28, 0.56, '1-2 km/h'), @(0.56, 0.83, '2-3 km/h'), @(0.83, 1.4, '3-5 km/h'), @(1.4, 2.8, '5-10 km/h'), @(2.8, 100, '>10 km/h'))
foreach ($f in $logs) {
    '  --- {0}' -f $f.Name
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($m in (HR $f)) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $rows.Add([pscustomobject]@{ v = (N $p[3]); az = (N $p[48]); tr = (N $p[62]); pa = (N $p[58]); rol = (N $p[6]); rb = (N $p[47]) })
    }
    foreach ($b in $bands) {
        $lo = $b[0]; $hi = $b[1]
        $et = New-Object System.Collections.Generic.List[double]; $dr = New-Object System.Collections.Generic.List[double]; $rr = New-Object System.Collections.Generic.List[double]
        $n = 0
        foreach ($r in $rows) {
            if (($r.v -ne $r.v) -or ($r.v -lt $lo) -or ($r.v -ge $hi)) { continue }
            $n++
            if (($r.az -eq $r.az) -and ($r.tr -eq $r.tr)) { $e = [math]::Abs((W ($r.az + 88 - $r.tr))); if ($e -lt 90) { $et.Add($e) } }
            if ($r.pa -eq $r.pa) { $dr.Add([math]::Abs((W $r.pa))) }
            if (($r.rol -eq $r.rol) -and ($r.rb -eq $r.rb)) { $d = [math]::Abs($r.rb - $r.rol); if ($d -lt 30) { $rr.Add($d) } }
        }
        if ($n -gt 0) { '     {0,-11} n={1,5}  err p50 {2,5:N2} p90 {3,6:N2} | drift p50 {4,5:N2} p90 {5,6:N2} | rollDiff p50 {6,5:N2} p90 {7,5:N2}' -f $b[2], $n, (Pk $et 0.5), (Pk $et 0.9), (Pk $dr 0.5), (Pk $dr 0.9), (Pk $rr 0.5), (Pk $rr 0.9) }
    }
}

''
'### 3) POSITIONSSPRUENGE (aus pub_lat/pub_lon) und Zuordnung zur Empfangsqualitaet'
foreach ($f in $logs) {
    $prev = $null; $n = 0; $jumpN = 0
    $jump = New-Object System.Collections.Generic.List[double]
    $jFix = @{}; $jAtt = @{}; $jSd = @{}; $jBl = @{}
    foreach ($m in (HR $f)) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $la = N $p[98]; $lo = N $p[99]; $t = N $p[0]; $v = N $p[3]
        if (($la -eq $la) -and ($lo -eq $lo) -and ($la -ne 0)) {
            if ($null -ne $prev) {
                $dt = ($t - $prev.t) / 1000.0
                if (($dt -gt 0.02) -and ($dt -lt 1.0)) {
                    $dy = ($la - $prev.la) * 111320.0
                    $dx = ($lo - $prev.lo) * 111320.0 * [math]::Cos($la * [math]::PI / 180.0)
                    $d = [math]::Sqrt($dx * $dx + $dy * $dy)
                    $allow = [math]::Max(1.5 * $v * $dt + 0.15, 0.40)
                    $n++
                    if ($d -gt $allow) {
                        $jumpN++; $jump.Add($d)
                        foreach ($kv in @(@($jFix, 9), @($jAtt, 91), @($jSd, 89), @($jBl, 25))) {
                            $k = '' + (N $p[$kv[1]]); if (-not $kv[0].ContainsKey($k)) { $kv[0][$k] = 0 }; $kv[0][$k]++
                        }
                    }
                }
            }
            $prev = [pscustomobject]@{ la = $la; lo = $lo; t = $t }
        }
    }
    function TopH($h) { (($h.GetEnumerator() | Sort-Object { -$_.Value } | Select-Object -First 4 | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' ') }
    '  {0,-48} Schritte={1,5} Spruenge={2,4} ({3,5:N1}%) p50 {4,5:N2} max {5,6:N2} | fixQ: {6} | att_q: {7} | sd: {8} | base_dev: {9}' -f `
        $f.Name, $n, $jumpN, (100.0 * $jumpN / [math]::Max(1, $n)), (Pk $jump 0.5), (Pk $jump 1.0), (TopH $jFix), (TopH $jAtt), (TopH $jSd), (TopH $jBl)
}

''
'### 4) ROLL: benutzter Weg (roll_src) und Guete des Ersatzes'
foreach ($f in $logs) {
    $src = @{}; $live = New-Object System.Collections.Generic.List[double]; $imuD = New-Object System.Collections.Generic.List[double]; $n = 0
    foreach ($m in (HR $f)) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $n++
        $k = '' + $p[75]; if (-not $src.ContainsKey($k)) { $src[$k] = 0 }; $src[$k]++
        $rol = N $p[6]; $rb = N $p[47]; $im = N $p[73]
        if (($rol -eq $rol) -and ($rb -eq $rb)) { $live.Add([math]::Abs($rb - $rol)) }
        if (($rol -eq $rol) -and ($im -eq $im) -and ([math]::Abs($im) -lt 20)) { $imuD.Add([math]::Abs($im - $rol)) }
    }
    '  {0,-48} n={1,5} roll_src: {2} | |roll_bridge-raw| RMS {3,5:N2} p90 {4,5:N2} | |imu_roll-raw| RMS {5,5:N2} p90 {6,5:N2} (n {7,5})' -f `
        $f.Name, $n, (($src.GetEnumerator() | Sort-Object { -$_.Value } | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ' '), (Rms $live), (Pk $live 0.9), (Rms $imuD), (Pk $imuD 0.9), $imuD.Count
}

''
'### 5) ZUSTAND / ROHQUELLE (%)'
foreach ($f in $logs) {
    $st = @{}; $sr = @{}; $n = 0
    foreach ($m in (HR $f)) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $n++
        foreach ($kv in @(@($st, 15), @($sr, 14))) { $k = '' + $p[$kv[1]]; if (-not $kv[0].ContainsKey($k)) { $kv[0][$k] = 0 }; $kv[0][$k]++ }
    }
    '  {0,-48} state: {1} | src: {2}' -f $f.Name, `
        (($st.GetEnumerator() | Sort-Object { -$_.Value } | ForEach-Object { "$($_.Key)={0:N1}%" -f (100.0 * $_.Value / $n) }) -join ' '), `
        (($sr.GetEnumerator() | Sort-Object { -$_.Value } | ForEach-Object { "$($_.Key)={0:N1}%" -f (100.0 * $_.Value / $n) }) -join ' ')
}

''
'### 6) DIE SCHLECHTESTEN 12 EPISODEN JE LOG (nach errTrack) - Mechanismus im Detail'
foreach ($f in $logs) {
    '  --- {0}' -f $f.Name
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($m in (HR $f)) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $v = N $p[3]; if (($v -ne $v) -or ($v -le 0.05)) { continue }
        $az = N $p[48]; $tr = N $p[62]
        if (($az -ne $az) -or ($tr -ne $tr)) { continue }
        $e = [math]::Abs((W ($az + 88 - $tr))); if ($e -gt 90) { $e = 0 }
        $list.Add([pscustomobject]@{ e = $e; t = (N $p[0]); v = $v; st = '' + $p[15]; sr = '' + $p[14]; aq = (N $p[91]); sd = (N $p[89]); hd = (N $p[57]); az = $az; at = (N $p[5]); pa = (N $p[58]); pl = (N $p[65]); rs = '' + $p[75]; rb = (N $p[47]); ro = (N $p[6]) })
    }
    $top = $list | Sort-Object { -$_.e } | Select-Object -First 12
    foreach ($r in $top) {
        '     t={0,7:N0} v={1,4:N2} err={2,5:N1} st={3,-11} src={4,-5} aq={5} sd={6,4:N1} hdop={7,4:N1} az_out={8,6:N1} att={9,6:N1} psi_att={10,6:N1} publim={11} roll_src={12,3} roll={13,5:N1}/{14,5:N1}' -f `
            $r.t, $r.v, $r.e, $r.st, $r.sr, $r.aq, $r.sd, $r.hd, $r.az, $r.at, $r.pa, $r.pl, $r.rs, $r.ro, $r.rb
    }
}
