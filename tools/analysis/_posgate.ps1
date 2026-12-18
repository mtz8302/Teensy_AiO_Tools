param([string]$Match = '2026-10-06 20', [double]$SigFac = 2.5, [double]$SpeedFac = 1.2, [double]$FloorM = 0.03, [int]$Top = 5)
# =================================================================================
# _posgate.ps1 (2026-10-06) - Trockenlauf fuer das POSITIONS-GATE.
#   Toleranz = SigFac * pos_sigma_m + SpeedFac * v*dt + FloorM
#   -> kein Festmeter: bei Schleichfahrt/RTK ist sigma klein (1...3 cm) und die
#      Toleranz damit wenige cm (Betreiber: "0,25 m sind bei Schleichfahrt viel").
#   AUSNAHME: wenn sich die Qualitaet in diesem Fix VERBESSERT hat (fixQ besser ODER
#      sigma deutlich kleiner), dann ist der Sprung eine echte Korrektur (float->fix)
#      und MUSS durch ("hart springen ist ok").
#   Spalten (0-basiert): 0 t, 3 v, 9 fixQ, 40 pos_sigma_m, 98 pub_lat, 99 pub_lon
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }

foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $t = [IO.File]::ReadAllText($f.FullName)
    $plat = [double]::NaN; $plon = [double]::NaN; $pt = [double]::NaN; $psig = [double]::NaN; $pfq = [double]::NaN
    $t0 = [double]::NaN; $n = 0; $nCatch = 0; $nExempt = 0
    $hits = New-Object System.Collections.Generic.List[object]
    foreach ($m in [regex]::Matches($t, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 100) { continue }
        $n++
        $la = N $p[98]; $lo = N $p[99]; $ts = N $p[0]; $v = N $p[3]; $sig = N $p[40]; $fq = N $p[9]
        if ($t0 -ne $t0) { $t0 = $ts }
        if (($la -eq $la) -and ($lo -eq $lo) -and ([math]::Abs($la) -gt 1.0) -and ($plat -eq $plat) -and ([math]::Abs($plat) -gt 1.0)) {
            $mlat = 111320.0; $mlon = 111320.0 * [math]::Cos($la * 0.017453292519943295)
            $dn = ($la - $plat) * $mlat; $de = ($lo - $plon) * $mlon
            $s = [math]::Sqrt($dn * $dn + $de * $de)
            $dt = ($ts - $pt) / 1000.0
            if (($dt -gt 0.02) -and ($dt -lt 0.3) -and ($v -eq $v) -and ($sig -eq $sig)) {
                $tol = $SigFac * $sig + $SpeedFac * $v * $dt + $FloorM
                if ($s -gt $tol) {
                    $nCatch++
                    $qBetter = (($fq -eq $fq) -and ($pfq -eq $pfq) -and ($fq -gt $pfq)) -or
                               (($psig -eq $psig) -and ($sig -lt 0.5 * $psig))
                    if ($qBetter) { $nExempt++ } else { $hits.Add([pscustomobject]@{ t = ($ts - $t0) / 1000.0; s = $s; v = $v; sig = $sig; tol = $tol; fq = $fq; pfq = $pfq }) }
                }
            }
        }
        $plat = $la; $plon = $lo; $pt = $ts; $psig = $sig; $pfq = $fq
    }
    ''; '=' * 96
    ' {0}' -f $f.Name
    '   n={0}  ueber Toleranz: {1}   davon Qualitaetssprung (durchlassen): {2}   echt verdaechtig: {3}' -f $n, $nCatch, $nExempt, $hits.Count
    if ($hits.Count -gt 0) {
        '     {0,7} {1,6} {2,5} {3,6} {4,6} {5,4} {6,4}' -f 't_s', 'step', 'v', 'sig', 'tol', 'fq', 'vorher'
        foreach ($h in ($hits | Sort-Object s -Descending | Select-Object -First $Top)) {
            '     {0,7:N1} {1,6:N2} {2,5:N1} {3,6:N2} {4,6:N2} {5,4:N0} {6,4:N0}' -f $h.t, $h.s, $h.v, $h.sig, $h.tol, $h.fq, $h.pfq
        }
    }
}
