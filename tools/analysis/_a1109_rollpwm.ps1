# _a1109_rollpwm.ps1 - 2026-11-09. SCHWINGT DER ROLL MIT DER LENKUNG?
#
# Betreiber: "bei beiden Geschwindigkeiten hat sich das roll von -4 bis +4 und zurueck bewegt,
# obwohl die strasse eben war. in der position hat das dann 15 cm ausgemacht" und
# "du kannst die wellen im roll vermutlich im pwm des autosteer sehen".
#
# Drei Fragen:
#   1) Welche Periode hat die Rollwelle? (Nulldurchgaenge mit Hysterese, keine FFT)
#   2) Eilt der Roll dem Lenksoll (aog_tgt/pwm) voraus oder nach? -> Kreuzkorrelation
#      Ein Peak bei negativem Lag heisst: LENKUNG macht den Roll (Fahrzeug wankt).
#      Ein Peak bei positivem Lag heisst: ROLL macht die Lenkung (Rueckkopplung ueber Position).
#   3) Schwingt der Roll auch, wenn die Lenkung steht? (|pwm| klein) -> dann ist er echt.
#
# Spalten (0-basiert, gegen HR_HDR geprueft): 0 t | 3 v | 6 roll roh | 10 wheel(VWAS)
#   47 roll_bridge | 49 aog_tgt_deg | 50 pwm | 62 travel
param([string]$Filter = '2026-11-09*PP*', [double]$HystDeg = 1.0)
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function Pk($l, [double]$p) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($p * ($a.Count - 1))] }
function Sd($l) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -lt 3) { return [double]::NaN }; $m = ($a | Measure-Object -Average).Average; $s = 0.0; foreach ($x in $a) { $s += ($x - $m) * ($x - $m) }; return [math]::Sqrt($s / ($a.Count - 1)) }
function Corr($a, $b, [int]$lag, [int]$n) {
    # Pearson zwischen a[k] und b[k-lag]
    $sa = 0.0; $sb = 0.0; $c = 0
    $i0 = [Math]::Max(0, $lag); $i1 = [Math]::Min($n, $n + $lag)
    for ($k = $i0; $k -lt $i1; $k++) { $j = $k - $lag; $x = $a[$k]; $y = $b[$j]; if (($x -eq $x) -and ($y -eq $y)) { $sa += $x; $sb += $y; $c++ } }
    if ($c -lt 30) { return [double]::NaN }
    $ma = $sa / $c; $mb = $sb / $c
    $va = 0.0; $vb = 0.0; $cab = 0.0
    for ($k = $i0; $k -lt $i1; $k++) { $j = $k - $lag; $x = $a[$k]; $y = $b[$j]; if (($x -eq $x) -and ($y -eq $y)) { $dx = $x - $ma; $dy = $y - $mb; $va += $dx * $dx; $vb += $dy * $dy; $cab += $dx * $dy } }
    if ($va -le 0 -or $vb -le 0) { return [double]::NaN }
    return $cab / [math]::Sqrt($va * $vb)
}

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$logs = @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)

foreach ($f in $logs) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $t = New-Object System.Collections.Generic.List[double]
    $v = New-Object System.Collections.Generic.List[double]
    $rb = New-Object System.Collections.Generic.List[double]
    $ro = New-Object System.Collections.Generic.List[double]
    $tg = New-Object System.Collections.Generic.List[double]
    $pw = New-Object System.Collections.Generic.List[double]
    $wh = New-Object System.Collections.Generic.List[double]
    foreach ($m in $rows) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { continue }
        $t.Add((N $p[0])); $v.Add((N $p[3])); $ro.Add((N $p[6])); $rb.Add((N $p[47]))
        $tg.Add((N $p[49])); $pw.Add((N $p[50])); $wh.Add((N $p[10]))
    }
    $n = $t.Count
    if ($n -lt 200) { continue }

    # --- 1) Perioden der Rollwelle: Nulldurchgaenge mit Hysterese
    $nul = New-Object System.Collections.Generic.List[double]
    $arm = 0; $sign = 0
    for ($k = 0; $k -lt $n; $k++) {
        $x = $rb[$k]; if ($x -ne $x) { continue }
        if ($arm -eq 0 -and [math]::Abs($x) -gt $HystDeg) { $sign = if ($x -gt 0) { 1 } else { -1 }; $arm = 1 }
        elseif ($arm -eq 1 -and (($x * $sign) -lt (-1.0 * $HystDeg))) { $nul.Add($t[$k] / 1000.0); $sign = -$sign }
    }
    $per = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $nul.Count; $i++) { $per.Add(2.0 * ($nul[$i] - $nul[$i - 1])) }

    # --- 2) Kreuzkorrelation Roll gegen Lenksoll und PWM (Lags in Frames = 0,1 s)
    $lags = @(-30, -20, -15, -10, -8, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 8, 10, 15, 20, 30)
    $bestT = [pscustomobject]@{ lag = 0; r = -2.0 }
    $bestP = [pscustomobject]@{ lag = 0; r = -2.0 }
    $lineT = @(); $lineP = @()
    foreach ($L in $lags) {
        $r1 = Corr $rb $tg $L $n
        $r2 = Corr $rb $pw $L $n
        $lineT += ('{0}:{1:N2}' -f $L, $r1)
        $lineP += ('{0}:{1:N2}' -f $L, $r2)
        if ($r1 -eq $r1 -and $r1 -gt $bestT.r) { $bestT = [pscustomobject]@{ lag = $L; r = $r1 } }
        if ($r2 -eq $r2 -and $r2 -gt $bestP.r) { $bestP = [pscustomobject]@{ lag = $L; r = $r2 } }
    }

    # --- 3) Roll bei stehender und bei arbeitender Lenkung
    $still = New-Object System.Collections.Generic.List[double]
    $aktiv = New-Object System.Collections.Generic.List[double]
    $pws = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $n; $k++) {
        $x = $rb[$k]; $q = $pw[$k]; if (($x -ne $x) -or ($q -ne $q)) { continue }
        if ($v[$k] -lt 0.3) { continue }
        $pws.Add([math]::Abs($q))
        if ([math]::Abs($q) -lt 3.0) { $still.Add($x) } elseif ([math]::Abs($q) -gt 15.0) { $aktiv.Add($x) }
    }

    ''
    '=== {0}   Frames {1}' -f $f.Name, $n
    '  Roll-Bereich       : {0:N2} ... {1:N2} Grad (Spanne {2:N2}) | roh {3:N2} ... {4:N2}' -f (Pk $rb 0.0), (Pk $rb 1.0), ((Pk $rb 1.0) - (Pk $rb 0.0)), (Pk $ro 0.0), (Pk $ro 1.0)
    '  Roll-Welle         : {0} Nulldurchgaenge (Hysterese {1:N1} Grad) -> Periode p50 {2:N1} s  p10 {3:N1} s  p90 {4:N1} s' -f $nul.Count, $HystDeg, (Pk $per 0.5), (Pk $per 0.1), (Pk $per 0.9)
    '  |pwm|              : p50 {0:N1} p90 {1:N1} max {2:N0}' -f (Pk $pws 0.5), (Pk $pws 0.9), (Pk $pws 1.0)
    '  Roll-Streuung      : bei |pwm| < 3 (Lenkung steht) sd {0:N2} Grad (n {1})  |  bei |pwm| > 15 sd {2:N2} Grad (n {3})' -f (Sd $still), $still.Count, (Sd $aktiv), $aktiv.Count
    '  Kreuzkorrelation Roll vs. aog_tgt (Lag > 0 = Roll eilt voraus = Roll MACHT die Lenkung):'
    '     ' + ($lineT -join '  ')
    '     bester Lag {0} Frames ({1:N2} s), r = {2:N3}' -f $bestT.lag, ($bestT.lag * 0.1), $bestT.r
    '  Kreuzkorrelation Roll vs. pwm:'
    '     ' + ($lineP -join '  ')
    '     bester Lag {0} Frames ({1:N2} s), r = {2:N3}' -f $bestP.lag, ($bestP.lag * 0.1), $bestP.r
}
