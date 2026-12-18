param([string]$Match = '2026-10-06', [double]$SpinDeg = 30.0, [double]$MinV = 1.0, [int]$Top = 5, [double]$BinS = 5.0)
# =================================================================================
# _spin.ps1 (2026-10-06) - zwei Symptome aus dem Fahrbericht:
#   (A) WEGDREHEN ("unter der Bruecke / unter den Baeumen dreht er sich weg"):
#       |az_out - travel_wit| > SpinDeg -> Episoden. Zusaetzlich wird geprueft, ob
#       die PSI-Seite (Modell) weggeht (dann ist der Empfaenger unschuldig) und ob
#       die Drehrate mit imurate/imu_flags zusammenfaellt (IMU treibt das Modell).
#   (B) SCHRAEGLAUF: Abweichung Fahrtrichtung gegen das, was AOG bekommt
#       (travel_wit - az_out) und gegen psi, in 5-s-Bins, nur v > MinV.
# Spalten (0-basiert nach 'HR,'), Quelle HeadingBridge.cpp:264-372.
# Zeilen sind Terminal-Mitschnitt: Trenner <\r><\n>, teils '>'-Praefix -> Regex.
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function W180([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function P([double[]]$a, [double]$p) { if ($null -eq $a -or $a.Count -eq 0) { return [double]::NaN }; $b = [double[]]$a.Clone(); [Array]::Sort($b); return $b[[int][math]::Floor($p * ($b.Count - 1))] }

foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -ge 100) { $rows.Add($p) }
    }
    $n = $rows.Count
    if ($n -lt 60) { ''; "$($f.Name): nur $n verwertbare HR-Zeilen - uebersprungen"; continue }
    $t = New-Object double[] $n;  $v = New-Object double[] $n;  $att = New-Object double[] $n
    $psi = New-Object double[] $n; $az = New-Object double[] $n; $trw = New-Object double[] $n
    $sd = New-Object double[] $n; $psd = New-Object double[] $n; $bdv = New-Object double[] $n; $mn = New-Object double[] $n
    $qf = New-Object double[] $n; $ir = New-Object double[] $n; $imf = New-Object double[] $n
    $st = New-Object string[] $n; $atq = New-Object double[] $n; $osn = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]
        $t[$i] = Num $r[0];   $v[$i] = Num $r[3];   $att[$i] = Num $r[5]
        $psi[$i] = Num $r[11]; $az[$i] = Num $r[48]; $trw[$i] = Num $r[77]
        $sd[$i] = Num $r[89]; $psd[$i] = Num $r[90]; $bdv[$i] = Num $r[25]
        $qf[$i] = Num $r[7];  $ir[$i] = Num $r[43];  $imf[$i] = Num $r[69]; $mn[$i] = Num $r[21]
        $st[$i] = $r[15];     $atq[$i] = Num $r[91];  $osn[$i] = Num $r[92]
    }
    $t0 = $t[0]; $durS = ($t[$n - 1] - $t0) / 1000.0
    $nLive = 0; $nProj = 0; $nOther = 0; $nV = 0
    for ($i = 0; $i -lt $n; $i++) { if ($st[$i] -eq 'LIVE') { $nLive++ } elseif ($st[$i] -eq 'proj') { $nProj++ } else { $nOther++ }; if ($v[$i] -gt $MinV) { $nV++ } }
    ''; '=' * 100
    ' {0}' -f $f.Name
    ' n={0}  Dauer {1:N0} s  v>{2:N1}: {3} ({4:N0}%)  state: LIVE {5} / proj {6} / sonst {7}' -f $n, $durS, $MinV, $nV, (100.0 * $nV / [math]::Max(1, $n)), $nLive, $nProj, $nOther

    # ---- (A) Wegdreh-Episoden: az_out gegen travel_wit -------------------------
    $eps = New-Object System.Collections.Generic.List[object]
    $inEp = $false; $s = 0; $mxA = 0.0; $mxP = 0.0; $mxR = 0.0
    for ($i = 1; $i -lt $n; $i++) {
        $d = [double]::NaN; if (($i -ge 15) -and ($trw[$i] -gt 0.5) -and ($trw[$i] -eq $trw[$i]) -and ($psi[$i] -eq $psi[$i])) { $d = [math]::Abs((W180 ($psi[$i] - $trw[$i]))) }
        $dp = 0.0; if (($trw[$i] -gt 0.5) -and ($trw[$i] -eq $trw[$i]) -and ($psi[$i] -eq $psi[$i])) { $dp = [math]::Abs((W180 ($az[$i] - $mn[$i] - $trw[$i]))) }
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0; $rate = 0.0
        if ($dt -gt 0.0 -and $psi[$i] -eq $psi[$i] -and $psi[$i - 1] -eq $psi[$i - 1]) { $rate = [math]::Abs((W180 ($psi[$i] - $psi[$i - 1]))) / $dt }
        if ($d -eq $d -and $d -gt $SpinDeg) {
            if (-not $inEp) { $inEp = $true; $s = $i; $mxA = 0.0; $mxP = 0.0; $mxR = 0.0 }
            if ($d -gt $mxA) { $mxA = $d }; if ($dp -gt $mxP) { $mxP = $dp }; if ($rate -gt $mxR) { $mxR = $rate }
        } elseif ($inEp) {
            $eps.Add([pscustomobject]@{ s = $s; e = $i - 1; durS = ($t[$i - 1] - $t[$s]) / 1000.0; dAz = $mxA; dPsi = $mxP; rate = $mxR })
            $inEp = $false
        }
    }
    if ($inEp) { $eps.Add([pscustomobject]@{ s = $s; e = $n - 1; durS = ($t[$n - 1] - $t[$s]) / 1000.0; dAz = $mxA; dPsi = $mxP; rate = $mxR }) }
    ' (A) WEGDREHEN: {0} Episoden mit |az_out - Fahrtrichtung| > {1:N0} Grad' -f $eps.Count, $SpinDeg
    if ($eps.Count -gt 0) {
        '   {0,7} {1,7} {2,7} {3,8} {4,8} {5,8} {6,5} {7,6} {8,6} {9,6} {10,6} {11,7} {12,6} {13,6} {14,7}' -f 'i0', 't_s', 'dur_s', 'dAzOut', 'dPsi', 'psiRate', 'v', 'qf', 'attq', 'outsn', 'imuF', 'imuRate', 'sd', 'bdv', 'state'
        foreach ($e in ($eps | Sort-Object dAz -Descending | Select-Object -First $Top)) {
            $sx = $e.s
            '   {0,7} {1,7:N1} {2,7:N1} {3,8:N1} {4,8:N1} {5,8:N0} {6,5:N1} {7,6:N0} {8,6:N0} {9,6:N0} {10,6:N0} {11,7:N0} {12,6:N1} {13,6:N1} {14,7}' -f $sx, (($t[$sx] - $t0) / 1000.0), $e.durS, $e.dAz, $e.dPsi, $e.rate, $v[$sx], $qf[$sx], $atq[$sx], $osn[$sx], $imf[$sx], $ir[$sx], $sd[$sx], $bdv[$sx], $st[$sx]
        }
    }

    # ---- (B) Schraeglauf: Bins von BinS Sekunden, nur v > MinV ----------------
    $bList = New-Object System.Collections.Generic.List[object]
    $cur = New-Object System.Collections.Generic.List[double]
    $curP = New-Object System.Collections.Generic.List[double]
    $curV = New-Object System.Collections.Generic.List[double]
    $binStart = 0.0
    for ($bi = 0; $bi -lt $n; $bi++) {
        $ts = ($t[$bi] - $t0) / 1000.0
        if ((($ts - $binStart) -gt $BinS) -and ($cur.Count -gt 0)) {
            $bList.Add([pscustomobject]@{ t = $binStart; dAz = (P $cur.ToArray() 0.5); dPsi = (P $curP.ToArray() 0.5); v = (P $curV.ToArray() 0.5); k = $cur.Count })
            $cur = New-Object System.Collections.Generic.List[double]
            $curP = New-Object System.Collections.Generic.List[double]
            $curV = New-Object System.Collections.Generic.List[double]
            $binStart = $ts
        }
        if (($v[$bi] -gt $MinV) -and ($trw[$bi] -gt 0.5) -and ($trw[$bi] -eq $trw[$bi]) -and ($az[$bi] -eq $az[$bi])) {
            $cur.Add((W180 ($trw[$bi] - $az[$bi]))); $curP.Add((W180 ($trw[$bi] - $psi[$bi]))); $curV.Add($v[$bi])
        }
    }
    if ($cur.Count -gt 0) { $bList.Add([pscustomobject]@{ t = $binStart; dAz = (P $cur.ToArray() 0.5); dPsi = (P $curP.ToArray() 0.5); v = (P $curV.ToArray() 0.5); k = $cur.Count }) }
    $aA = New-Object System.Collections.Generic.List[double]
    $aP = New-Object System.Collections.Generic.List[double]
    foreach ($b in $bList) { if ($b.dAz -eq $b.dAz) { $aA.Add([math]::Abs($b.dAz)) }; if ($b.dPsi -eq $b.dPsi) { $aP.Add([math]::Abs($b.dPsi)) } }
    $arrA = $aA.ToArray(); $arrP = $aP.ToArray()
    ' (B) SCHRAEGLAUF (travel - az_out; + = AOG faehrt schraeg): Bins total {0}, BinS {1:N0} s' -f $bList.Count, $BinS
    '   |Schraeglauf| vs az_out: p50 {0:N1}  p90 {1:N1}  max {2:N1} Grad     vs psi: p50 {3:N1}  p90 {4:N1}  max {5:N1}' -f (P $arrA 0.5), (P $arrA 0.9), (P $arrA 1.0), (P $arrP 0.5), (P $arrP 0.9), (P $arrP 1.0)
    '   {0,7} {1,9} {2,9} {3,7} {4,5}' -f 't_s', 'skew_az', 'skew_psi', 'v', 'n'
    foreach ($b in ($bList | Sort-Object { [math]::Abs($_.dAz) } -Descending | Select-Object -First $Top)) {
        '   {0,7:N0} {1,9:N1} {2,9:N1} {3,7:N1} {4,5:N0}' -f $b.t, $b.dAz, $b.dPsi, $b.v, $b.k
    }
}

