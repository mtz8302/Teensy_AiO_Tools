param([string]$Filter = '2026-10-03 16*')
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# WHAT CARRIES THE HEADING AT CRAWL SPEED - AND WHAT HAPPENS WHEN THE RECEPTION GOES?
# ---------------------------------------------------------------------------------
# The prediction (HeadingBridge.cpp:1912) is
#     if (imuRateActive || ((speedMps > 0.1f) && wheelRateUsable))
#         psi += (57.3 * v * tan(delta)/L) * dt        // else: psi HOLDS
# and the net rate bound (kinematicRateBoundDegS) is 57.3*v*tan(|wheel|+2)/L + 2 deg/s.
# Both are proportional to v, so this bins by speed and reports per bin:
#
#   LIVE/att  the heading came from the ATTITUDE (the good case)
#   yawZer    yaw_zeroed = 1: the kinematic model was SKIPPED because the wheel angle was
#             not usable -> psi HELD, nothing propagated it
#   netclip   netclip = 1: the R1 bound had to clip psi this tick
#   psiHold   |yawRate| < 0.05 deg/s -> psi was not propagated at all this tick
#   |yr| p50  the rate that actually drove psi
#   cogBad    COG not usable (a reception indicator)
#   posBad    no fix bit in gps_flags (the position is gone)
# =================================================================================
$BIN = @(0.1, 0.3, 1.0, 2.0, 1.0e9)
$LBL = @('< 0.1', '0.1-0.3', '0.3-1.0', '1.0-2.0', '> 2.0')

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 100) { continue }
    $n = $d.n
    ''; '================ {0}   ({1} frames)' -f $f.Name, $n
    '   {0,-8} {1,6} {2,8} {3,7} {4,8} {5,8} {6,9} {7,7} {8,7}' -f `
        'v m/s', 'share', 'LIVE/att', 'yawZer', 'netclip', 'psiHold', '|yr| p50', 'cogBad', 'posBad'
    for ($b = 0; $b -lt $BIN.Count; $b++) {
        $lo = 0.0; if ($b -gt 0) { $lo = $BIN[$b - 1] }
        $hi = $BIN[$b]
        $c = 0; $live = 0; $wz = 0; $cl = 0; $hold = 0; $cogb = 0; $posb = 0
        $yrs = New-Object System.Collections.Generic.List[double]
        for ($k = 0; $k -lt $n; $k++) {
            $v = $d.v_mps[$k]
            if ($v -lt $lo -or $v -ge $hi) { continue }
            $c++
            if ([string]$d.str.state[$k] -eq 'LIVE' -and [string]$d.str.src[$k] -eq 'att') { $live++ }
            if ($d.yaw_zeroed[$k] -eq 1) { $wz++ }
            if ($d.netclip[$k] -eq 1) { $cl++ }
            $y = [math]::Abs($d.yr[$k])
            $yrs.Add($y)
            if ($y -lt 0.05) { $hold++ }
            if ($d.cog_ok[$k] -eq 0) { $cogb++ }
            if (($d.gps_flags[$k] -band 8) -eq 0) { $posb++ }
        }
        if ($c -lt 20) { continue }
        '   {0,-8} {1,5:N1}% {2,7:N1}% {3,6:N1}% {4,7:N1}% {5,7:N1}% {6,9:N2} {7,6:N1}% {8,6:N1}%' -f `
            $LBL[$b], (100.0 * $c / $n), (100.0 * $live / $c), (100.0 * $wz / $c), (100.0 * $cl / $c), `
            (100.0 * $hold / $c), (Pct $yrs 0.5), (100.0 * $cogb / $c), (100.0 * $posb / $c)
    }
}
