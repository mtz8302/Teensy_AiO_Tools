# _whythemodel.ps1 - Warum ist die Vorhersage schlecht, wenn die Fahrt stetig ist?
# Getestet werden die Kandidaten:
#   1. Traegt der Modell-Yawrate (yr, col 55) ueberhaupt? -> Abgleich mit der Messung.
#   2. Ist die IMU aktiv? (imu_flags col 69, imurate col 43, imu_q col 71, yawbias col 44)
#   3. Ist der Lenkwinkel glaubwuerdig? (wq col 56, wheel col 10)
#   4. Injiziert der Sidehill/Roll-Term die kaputte Roll? (corr(yr, roll_raw col 6))
#   5. Laeuft der Lenkwinkel-Bias weg? (bias_deg col 13, sc_b col 52)
#   6. Ist die "Drift" ein Sprung (Re-Seed, >30 Grad/s) oder ein Bias (1-10 Grad/s)?
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Corr($x, $y) { $n = $x.Count; if ($n -lt 20) { return [double]::NaN }; $sx = 0.0; $sy = 0.0; $sxy = 0.0; $sxx = 0.0; $syy = 0.0; for ($i = 0; $i -lt $n; $i++) { $a = $x[$i]; $b = $y[$i]; if (($a -ne $a) -or ($b -ne $b)) { continue }; $sx += $a; $sy += $b; $sxy += $a * $b; $sxx += $a * $a; $syy += $b * $b }; $cf = $n * $sxx - $sx * $sx; $cg = $n * $syy - $sy * $sy; if (($cf -le 0) -or ($cg -le 0)) { return [double]::NaN }; return ($n * $sxy - $sx * $sy) / [math]::Sqrt($cf * $cg) }

foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    '  === {0}' -f $f.Name
    $prev = $null
    $drift = New-Object System.Collections.Generic.List[double]
    $spike = 0; $bias = 0; $tot = 0
    $yr = New-Object System.Collections.Generic.List[double]
    $imuR = New-Object System.Collections.Generic.List[double]
    $dif = New-Object System.Collections.Generic.List[double]
    $wq = New-Object System.Collections.Generic.List[double]
    $xs = New-Object System.Collections.Generic.List[double]; $ys = New-Object System.Collections.Generic.List[double]
    $flags = @{}; $biasDr = New-Object System.Collections.Generic.List[double]
    $measRate = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $v = N $p[3]; $aq = N $p[91]; $sd = N $p[89]
        $bad = (($aq -eq 0) -or ($sd -gt 1.5))
        $t = N $p[0]; $ps = N $p[11]; $ro = N $p[6]
        if ($bad -and ($v -eq $v) -and ($v -gt 1.0) -and ($ps -eq $ps)) {
            $tot++
            $k = '' + $p[69]; if (-not $flags.ContainsKey($k)) { $flags[$k] = 0 }; $flags[$k]++
            $yr.Add((N $p[55])); $imuR.Add((N $p[43])); $wq.Add((N $p[56]))
            $biasDr.Add((N $p[13]))
            $xs.Add($ro); $ys.Add((N $p[55]))
            if ($null -ne $prev) {
                $dt = ($t - $prev.t) / 1000.0
                if (($dt -gt 0.02) -and ($dt -lt 1.0)) {
                    $r = (W ($ps - $prev.ps)) / $dt
                    if ([math]::Abs($r) -lt 300) {
                        $drift.Add($r); $measRate.Add($r)
                        if ([math]::Abs($r) -gt 30) { $spike++ } elseif ([math]::Abs($r) -gt 0.5) { $bias++ }
                    }
                    if (($prev.yr -eq $prev.yr) -and ((N $p[55]) -eq (N $p[55]))) { $dif.Add([math]::Abs($r - (N $p[55]))) }
                }
            }
        }
        $prev = [pscustomobject]@{ t = $t; ps = $ps; yr = (N $p[55]) }
    }
    if ($tot -eq 0) { continue }
    '     Schlechte Lage & v>1 m/s: n={0,5}' -f $tot
    '     imu_flags: {0}' -f (($flags.GetEnumerator() | Sort-Object { -$_.Value } | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ')
    '     psi-Driftrate   : p50 {0,7:N2} p90 {1,7:N2} Grad/s  |  davon Sprung(>30): {2,4:N1}%  Bias(0,5-30): {3,4:N1}%' -f (Pk $drift 0.5), (Pk $drift 0.9), (100.0 * $spike / [math]::Max(1, $tot)), (100.0 * $bias / [math]::Max(1, $tot))
    '     Modell yr       : p50 {0,7:N2} p90 {1,7:N2} Grad/s   (Vorzeichen beachten: yr = Modell)' -f (Pk $yr 0.5), (Pk $yr 0.9)
    '     IMU imurate     : p50 {0,7:N2} p90 {1,7:N2} Grad/s' -f (Pk $imuR 0.5), (Pk $imuR 0.9)
    '     |Drift - yr|    : p50 {0,7:N2} p90 {1,7:N2} Grad/s  (= Modellfehler je Sekunde)' -f (Pk $dif 0.5), (Pk $dif 0.9)
    '     Lenkwinkel wq   : p50 {0,7:N2} p90 {1,7:N2} %' -f (Pk $wq 0.5), (Pk $wq 0.9)
    '     Bias bias_deg   : p50 {0,7:N2} p90 {1,7:N2} Grad' -f (Pk $biasDr 0.5), (Pk $biasDr 0.9)
    '     Korrelation yr<->roll_raw: {0:N3}   (hoch = Sidehill/Roll-Term schiebt das Modell)' -f (Corr $xs $ys)
}
