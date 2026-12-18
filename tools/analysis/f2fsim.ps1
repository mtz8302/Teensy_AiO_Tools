param([string]$Filter = '2026-10-03 1*', [double]$MinDisp = 0.02)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# FIX-TO-FIX HEADING FROM A RING BUFFER (LOOK BACK) - OFFLINE SIMULATION
# ---------------------------------------------------------------------------------
# The bridge TODAY uses a FORWARD-looking window: start a reference point and wait until
# the machine is Config::minDisplacementForFixToFixM (0.5 m) away (HeadingBridge.cpp:2758).
# So a heading arrives only every 0.5/v seconds. WheelAngleFusion already solved exactly
# this with a 300-sample ring buffer and a LOOK-BACK (WheelAngleFusion.h:1038, window
# minDistanceForCurvature = 0.10 m). This tool does the same on the recorded positions.
#
# VALIDATION SET: frames with cog_ok = 1, where the receiver's VTG course is valid. The
# COG and a fix-to-fix heading measure the SAME thing (direction of travel), so the COG is
# an independent reference for the COMPUTATION. sigma is reported per BASELINE LENGTH, so
# the result transfers to crawl speed (where the baseline is short).
#
#   chord  = atan2 between the two window end points (what the bridge does today)
#   LSQ    = principal axis of ALL points in the window (averages N samples)
#   theo   = atan(posSigma / (d * sqrt(N))) in deg - the expected floor for LSQ
#
# NOTE: the log stores lat/lon with %.7f = ~1.1 cm quantisation, which is the same order
# as RTK-fixed noise. The measured scatter is therefore an UPPER BOUND, not a floor.
# =================================================================================
$WIN = @(1000, 2000, 3000)
$DBIN = @(0.05, 0.10, 0.20, 0.30, 0.50, 1.00, 3.00, 1.0e9)
$DLBL = @('0.02-0.05', '0.05-0.10', '0.10-0.20', '0.20-0.30', '0.30-0.50', '0.50-1.0', '1.0-3.0', '> 3.0')

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 200) { continue }
    $n = $d.t_ms.Count
    # --- local metres (small-area flat earth, plenty for a 3 m window) -------------
    # NOTE: PowerShell variable names are case-INsensitive. Do not name the north
    # coordinate $N: that would overwrite $n (the row count) with a zero array.
    $lat0 = $d.lat[0]
    $mN = 111132.92
    $mE = 111320.0 * [math]::Cos($lat0 * 3.14159265358979323846 / 180.0)
    $E = New-Object double[] $n
    $Nr = New-Object double[] $n
    for ($k = 0; $k -lt $n; $k++) { $E[$k] = ($d.lon[$k] - $d.lon[0]) * $mE; $Nr[$k] = ($d.lat[$k] - $lat0) * $mN }
    $co = $d.cog_ok
    $cg = $d.cog_deg
    # --- new-fix frames only: the firmware window runs per fix, not per 100 Hz tick -
    # A fix is a NEW POSITION. fix_cnt is logged too, but a missing/constant column must
    # not silently produce an empty run, so the position change is the authority here.
    $fx = New-Object System.Collections.Generic.List[int]
    for ($k = 0; $k -lt $n; $k++) {
        if ($k -eq 0 -or $d.lat[$k] -ne $d.lat[$k - 1] -or $d.lon[$k] -ne $d.lon[$k - 1]) { $fx.Add($k) }
    }
    $nf = $fx.Count
    $durS = ($d.t_ms[$n - 1] - $d.t_ms[0]) / 1000.0
    ''; '================ {0}   ({1} fixes of {2} frames in {3:N1} s = {4:N1} Hz)' -f `
        $f.Name, $nf, $n, $durS, ($nf / [math]::Max(0.1, $durS))
    '   sanity: v p50 {0:N2}  t0 {1}  tEnd {2}  lat0 {3:N7}' -f (Pct $d.v_mps 0.5), $d.t_ms[0], $d.t_ms[$n - 1], $d.lat[0]

    foreach ($W in $WIN) {
        $cnt = New-Object 'int[]' $DBIN.Count
        $accC = @{}; $accL = @{}
        for ($b = 0; $b -lt $DBIN.Count; $b++) {
            $accC[$b] = New-Object System.Collections.Generic.List[double]
            $accL[$b] = New-Object System.Collections.Generic.List[double]
        }
        $crawlHave = 0; $crawlTot = 0; $crawlD = New-Object System.Collections.Generic.List[double]
        $spdHave = 0; $spdTot = 0
        for ($q = 0; $q -lt $nf; $q++) {
            $k = $fx[$q]
            # oldest sample in the ring that is not older than the window
            $j = $k
            while ($j -gt 0 -and (($d.t_ms[$k] - $d.t_ms[$j - 1]) -le $W)) { $j-- }
            if ($j -eq $k) { continue }
            $dE = $E[$k] - $E[$j]; $dN = $Nr[$k] - $Nr[$j]
            $dist = [math]::Sqrt($dE * $dE + $dN * $dN)
            if ($dist -lt $MinDisp) { continue }
            $chord = [math]::Atan2($dE, $dN) * 57.29577951308232
            # principal axis of all samples in the window
            $m = $k - $j + 1
            $sx = 0.0; $sy = 0.0
            for ($p = $j; $p -le $k; $p++) { $sx += $E[$p]; $sy += $Nr[$p] }
            $sx /= $m; $sy /= $m
            $Sxx = 0.0; $Syy = 0.0; $Sxy = 0.0
            for ($p = $j; $p -le $k; $p++) {
                $ax = $E[$p] - $sx; $ay = $Nr[$p] - $sy
                $Sxx += $ax * $ax; $Syy += $ay * $ay; $Sxy += $ax * $ay
            }
            $th = 0.5 * [math]::Atan2(2.0 * $Sxy, $Sxx - $Syy)
            $lsq = [math]::Atan2([math]::Cos($th), [math]::Sin($th)) * 57.29577951308232
            if ([math]::Abs((Wrap180 ($lsq - $chord))) -gt 90.0) { $lsq = Wrap360 ($lsq + 180.0) }
            if ($d.v_mps[$k] -lt 0.3) { $crawlTot++; $crawlHave++; $crawlD.Add($dist) } else { $spdTot++; $spdHave++ }
            if ($co[$k] -lt 0.5) { continue }
            for ($b = 0; $b -lt $DBIN.Count; $b++) {
                $lo = 0.0; if ($b -gt 0) { $lo = $DBIN[$b - 1] }
                if ($dist -lt $lo -or $dist -ge $DBIN[$b]) { continue }
                $cnt[$b]++
                $accC[$b].Add([math]::Abs((Wrap180 ($chord - $cg[$k]))))
                $accL[$b].Add([math]::Abs((Wrap180 ($lsq - $cg[$k]))))
            }
        }
        '   --- window {0} ms ---' -f $W
        '   {0,-11} {1,7} {2,9} {3,9} {4,8} {5,9}' -f 'baseline m', 'n (cog)', 'chord p50', 'LSQ p50', 'LSQ p90', 'theo LSQ'
        $np = [int][math]::Max(2, [math]::Floor($W / 100.0))
        for ($b = 0; $b -lt $DBIN.Count; $b++) {
            if ($cnt[$b] -lt 30) { continue }
            $mid = $DBIN[$b]; if ($b -gt 0) { $mid = ($DBIN[$b - 1] + $DBIN[$b]) / 2.0 }
            $theo = [math]::Atan(0.015 / ($mid * [math]::Sqrt($np))) * 57.29577951308232
            '   {0,-11} {1,7} {2,9:N2} {3,9:N2} {4,8:N2} {5,9:N2}' -f `
                $DLBL[$b], $cnt[$b], (Pct $accC[$b] 0.5), (Pct $accL[$b] 0.5), (Pct $accL[$b] 0.9), $theo
        }
        '   crawl (v<0.3): {0} of {1} fixes have a heading = {2:N1}%   baseline p50 {3:N3} m p90 {4:N3} m' -f `
            $crawlHave, $crawlTot, (100.0 * $crawlHave / [math]::Max(1, $crawlTot)), (Pct $crawlD 0.5), (Pct $crawlD 0.9)
        '   at speed (v>=0.3): {0:N1}%' -f (100.0 * $spdHave / [math]::Max(1, $spdTot))
    }
}
