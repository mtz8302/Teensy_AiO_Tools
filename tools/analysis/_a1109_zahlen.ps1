# _a1109_zahlen.ps1 - 2026-11-09. Die "gesuchten" Konstanten aus dem LOG konstruieren.
#
# Betreiber-Regel: zuerst pruefen, ob die Zahl schon aus anderen Log-Werten ableitbar ist.
# Das gilt hier fuer alle vier offenen Punkte aus B11.23:
#   zoFits / ZO_Q_FITS_FULL  -> Spalte zo_fit (106) und zo_st (105)
#   rateLimitWheelFallbackDeg-> aus rl_allowed (82) gegen v rueckrechnen
#   Abbruch von updateZeroObserver -> zo_st-Verteilung (IDLE/ACQUIRE/HOLD/BLOCKED)
#   Deckel aktiv?            -> rl_clip (83) und out_lim (95)
#
# Kinematik (HeadingBridge::kinematicRateBoundDegS): allowed = hbModelRateDegS(wheelUse, v, L)
# + rateLimitMarginDegS.  hbModelRateDegS rechnet 57.2958 * v * tan(angle) / L. Mit bekanntem
# v und einer ANNAHME fuer L laesst sich wheelUse aus allowed zurueckrechnen - das ist der
# Fallback-Winkel, den der Deckel benutzt.
#
# Spalten (0-basiert): 0 t | 3 v | 54 wq | 82 rl_allowed | 83 rl_clip | 84 rl_path
#   95 out_lim | 104 zo_res | 105 zo_st | 106 zo_fit | 107 zo_gain
param(
    [string]$Filter = '2026-11-09*.txt',
    [double]$WheelbaseM = 2.50,
    [double]$MarginDegS = 0.0
)
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }

foreach ($f in @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $n = $rows.Count
    if ($n -lt 300) { continue }
    $fit = New-Object System.Collections.Generic.List[double]
    $st = @{}
    $allow = New-Object System.Collections.Generic.List[double]
    $clip = 0; $clipOn = 0
    $wheelEst = New-Object System.Collections.Generic.List[double]
    $wqMax = 0.0; $fitMax = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        $p = $rows[$i].Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { continue }
        $zf = N $p[106]; $zs = '' + $p[105]
        $v = N $p[3]; $al = N $p[82]; $cl = N $p[83]; $wq = N $p[54]
        if ($zf -eq $zf) { $fit.Add($zf); if ($zf -gt $fitMax) { $fitMax = $zf } }
        if (-not $st.ContainsKey($zs)) { $st[$zs] = 0 }
        $st[$zs]++
        if ($wq -eq $wq -and $wq -gt $wqMax) { $wqMax = $wq }
        if (($cl -eq $cl) -and ($cl -gt 0)) { $clipOn++ }
        $clip++
        if (($al -eq $al) -and ($al -gt 0) -and ($v -gt 0.3) -and ($al -lt 500)) {
            $allow.Add($al)
            # wheelUse = atan( (allowed - margin) * L / (57.2958 * v) )
            $arg = (($al - $MarginDegS) * $WheelbaseM) / (57.29577951308232 * $v)
            if ($arg -gt 0 -and $arg -lt 50) { $wheelEst.Add([math]::Atan($arg) * 57.29577951308232) }
        }
    }
    ''
    '=== {0}   (n {1})' -f $f.Name, $n
    '   zo_fit  : p50 {0,5:N0} p90 {1,5:N0} max {2,5:N0}  -> erreicht {3:N1} % des Maximums 255 ; wq max {4:N0}' -f (P $fit 0.5), (P $fit 0.9), $fitMax, (100.0 * $fitMax / 255.0), $wqMax
    '   zo_st   : ' + (($st.GetEnumerator() | Sort-Object { -$_.Value } | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ')
    '   rl_clip : gesetzt in {0} von {1} Frames ({2:N1} %)' -f $clipOn, $clip, (100.0 * $clipOn / [Math]::Max(1, $clip))
    '   rl_allowed: p50 {0,6:N1} p90 {1,6:N1} Grad/s  -> daraus wheelUse (L={2:N2} m, margin {3:N1}) p50 {4,5:N1} p90 {5,5:N1} Grad' -f (P $allow 0.5), (P $allow 0.9), $WheelbaseM, $MarginDegS, (P $wheelEst 0.5), (P $wheelEst 0.9)
}
