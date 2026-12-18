param([string]$Filter = '2026-10-03*16-*', [double]$WB = 2.14, [double]$Lrtk = 0.5, [double]$Lfloat = 1.0)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# FIX-TO-FIX OVER A DISTANCE GATED BY FIX QUALITY + STEERING FEED-FORWARD
# ---------------------------------------------------------------------------------
# Operator proposal 2026-10-03: keep the DISTANCE window (so the accuracy is
# guaranteed) but take it from a ring buffer (look back), length by fix quality:
#   fixQ = 4 (RTK fixed)  -> 0.5 m
#   fixQ < 4 (float/DGPS) -> 1.0 m
# And use the STEERING ANGLE to predict the direction of travel instead of letting
# the chord lag behind on a curve:
#
#   The chord over an arc of length L points at the MID-CHORD direction. The
#   instantaneous direction at the front end differs by  arc/2R  [rad] = 28.65*L/R [deg].
#   With the bicycle model 1/R = tan(delta)/WB  this is
#        correction = 57.29578 * (L/2) * tan(delta) / WB        [deg]
#   i.e. exactly the kinematic rate of the bridge, integrated over half a window.
#   Speed cancels out: the correction depends on L and delta only - which is why it
#   works at crawl as well as at speed.
#
# Reference is the receiver COG on frames with cog_ok = 1 (same physical quantity:
# direction of travel).
# =================================================================================
$R2D = 57.29577951308232
$DTOR = 0.017453292519943295

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.t_ms.Count -lt 300) { continue }
    $n = $d.t_ms.Count
    $lat0 = $d.lat[0]
    $mN = 111132.92
    $mE = 111320.0 * [math]::Cos($lat0 * 3.14159265358979323846 / 180.0)
    $E = New-Object double[] $n
    $Nr = New-Object double[] $n
    for ($k = 0; $k -lt $n; $k++) { $E[$k] = ($d.lon[$k] - $d.lon[0]) * $mE; $Nr[$k] = ($d.lat[$k] - $lat0) * $mN }
    $fx = New-Object System.Collections.Generic.List[int]
    for ($k = 0; $k -lt $n; $k++) {
        if ($k -eq 0 -or $d.lat[$k] -ne $d.lat[$k - 1] -or $d.lon[$k] -ne $d.lon[$k - 1]) { $fx.Add($k) }
    }
    $nf = $fx.Count
    $durS = ($d.t_ms[$n - 1] - $d.t_ms[0]) / 1000.0
    ''; '======== {0}   ({1} fixes, {2:N1} s, v p50 {3:N2} m/s)' -f $f.Name, $nf, $durS, (Pct $d.v_mps 0.5)
    $q4 = 0; $qlo = 0
    foreach ($k in $fx) { if ($d.fixQ[$k] -ge 4) { $q4++ } else { $qlo++ } }
    '   fixQ: RTK4 {0} ({1:N1}%)   <4 {2} ({3:N1}%)' -f $q4, (100.0 * $q4 / [math]::Max(1, $nf)), $qlo, (100.0 * $qlo / [math]::Max(1, $nf))

    $G = @{
        'RTK 0.50m' = @{ L = $Lrtk; n = 0; have = 0; c = @(); cs = @(); ls = @() }
        'FLT 1.00m' = @{ L = $Lfloat; n = 0; have = 0; c = @(); cs = @(); ls = @() }
    }
    $lags = New-Object System.Collections.Generic.List[double]
    $radius = New-Object System.Collections.Generic.List[double]

    foreach ($k in $fx) {
        $key = 'FLT 1.00m'; if ($d.fixQ[$k] -ge 4) { $key = 'RTK 0.50m' }
        $L = $G[$key].L
        $G[$key].n++
        # look BACK for the oldest sample that is still >= L away (ring buffer idea)
        $j = $k
        while ($j -gt 0) {
            $dEj = $E[$k] - $E[$j - 1]; $dNj = $Nr[$k] - $Nr[$j - 1]
            if ([math]::Sqrt($dEj * $dEj + $dNj * $dNj) -ge $L) { $j-- } else { break }
        }
        $dE = $E[$k] - $E[$j]; $dN = $Nr[$k] - $Nr[$j]
        $dist = [math]::Sqrt($dE * $dE + $dN * $dN)
        if ($dist -lt $L) { continue }           # dead zone: not enough travel yet
        $G[$key].have++
        $chord = [math]::Atan2($dE, $dN) * $R2D
        # steering over the window -> predict the direction of travel at the FRONT end
        $wsum = 0.0; $m = 0
        for ($p = $j; $p -le $k; $p++) { $wsum += $d.wheel_deg[$p]; $m++ }
        $wmean = $wsum / [math]::Max(1, $m)
        $radius.Add($WB / [math]::Max(0.001, [math]::Abs([math]::Tan($wmean * $DTOR))))
        $corr = $R2D * ($dist / 2.0) * [math]::Tan($wmean * $DTOR) / $WB
        $lags.Add($corr)
        # principal axis over the window (averages N samples)
        $sx = 0.0; $sy = 0.0
        for ($p = $j; $p -le $k; $p++) { $sx += $E[$p]; $sy += $Nr[$p] }
        $sx /= $m; $sy /= $m
        $Sxx = 0.0; $Syy = 0.0; $Sxy = 0.0
        for ($p = $j; $p -le $k; $p++) {
            $ax = $E[$p] - $sx; $ay = $Nr[$p] - $sy
            $Sxx += $ax * $ax; $Syy += $ay * $ay; $Sxy += $ax * $ay
        }
        $th = 0.5 * [math]::Atan2(2.0 * $Sxy, $Sxx - $Syy)
        $lsq = [math]::Atan2([math]::Cos($th), [math]::Sin($th)) * $R2D
        if ([math]::Abs((Wrap180 ($lsq - $chord))) -gt 90.0) { $lsq = Wrap360 ($lsq + 180.0) }
        if ($d.cog_ok[$k] -lt 0.5) { continue }
        $G[$key].c.Add([math]::Abs((Wrap180 ($chord - $d.cog_deg[$k]))))
        $G[$key].cs.Add([math]::Abs((Wrap180 (($chord + $corr) - $d.cog_deg[$k]))))
        $G[$key].ls.Add([math]::Abs((Wrap180 ($lsq - $d.cog_deg[$k]))))
    }

    '   {0,-11} {1,7} {2,8} {3,10} {4,10} {5,9} {6,10}' -f 'group', 'fixes', 'avail', 'chord p50', 'steer p50', 'LSQ p50', 'steer p90'
    foreach ($key in @('RTK 0.50m', 'FLT 1.00m')) {
        $g = $G[$key]
        if ($g.n -lt 20 -or $g.c.Count -lt 20) { continue }
        '   {0,-11} {1,7} {2,7:N1}% {3,10:N2} {4,10:N2} {5,9:N2} {6,10:N2}' -f `
            $key, $g.n, (100.0 * $g.have / $g.n), (Pct $g.c 0.5), (Pct $g.cs 0.5), (Pct $g.ls 0.5), (Pct $g.cs 0.9)
    }
    $lagsAbs = @($lags | ForEach-Object { [math]::Abs($_) })
    '   radius from wheel: p50 {0:N1} m  p10 {1:N1} m    steering correction |x| p50 {2:N2} deg p90 {3:N2} deg' -f `
        (Pct $radius 0.5), (Pct $radius 0.1), (Pct $lagsAbs 0.5), (Pct $lagsAbs 0.9)
    foreach ($cv in @(0.5, 0.2, 0.05)) {
        '   what-if v={0:N2} m/s : 0.5 m window = {1:N1} s   1.0 m = {2:N1} s   (the chord lag lasts that long)' -f `
            $cv, ($Lrtk / $cv), ($Lfloat / $cv)
    }
}
