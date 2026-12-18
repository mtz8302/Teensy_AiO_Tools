param([string]$Filter = '2026-10-04*', [double]$MinV = 1.0, [double]$MaxWheel = 10.0,
      [double]$MaxTurn = 4.0, [double]$MinPath = 0.5)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# IS THE PROJECTION A BETTER HEADING SOURCE THAN psi?
# ---------------------------------------------------------------------------------
# Operator question 2026-10-04: "if we have a good projection, psi is better, and then
# we decide how it is used". This tool tests that claim directly, WITHOUT a build:
#
# updateProjection() logs its own cross-track residual, so its heading measurement can be
# reconstructed exactly as the firmware computes it (HeadingBridge.cpp:3157):
#
#     proj_meas = psi - atan2(proj_ctk_m, proj_rng_m)
#
# (proj_rng_m is projPathM, the path length the model integrated along psi; the minus sign
# is the firmware's.) A position-anchored measurement like this cannot be wrong while the
# positions are right - IF it really is position anchored.
#
# Reported per log, on straight frames (v >= MinV, no reverse, |wheel| <= MaxWheel, the
# chord straightness over 1 s below MaxTurn deg, proj_rng_m >= MinPath):
#
#   err_psi   = travel - psi           the state error AOG steers away from
#   err_proj  = travel - proj_meas     what the projection WOULD have said
#   err_att   = travel - (att + 88.3)  the attitude path (should be ~0)
#
# and the decisive subset: the frames where |err_psi| is large. If err_proj is small there,
# the projection sees the error -> use it. If err_proj is as large as err_psi, the
# projection inherited it and cannot help (it measures its own integration).
#
# Plus the projection's health: proj_upd/s vs fix_cnt/s (must match - see README), the
# cross-track residual and the R the projection would apply.
# =================================================================================

$mm = 111320.0
$OFF = 88.3

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null
    try { $d = Read-HrLog $f.FullName } catch { Write-Host ("[skip] " + $f.Name); continue }
    if ($null -eq $d -or $d.n -lt 200) { continue }
    $n = $d.n

    $ePsi  = New-Object System.Collections.Generic.List[double]
    $eProj = New-Object System.Collections.Generic.List[double]
    $eAtt  = New-Object System.Collections.Generic.List[double]
    $cCtk  = New-Object System.Collections.Generic.List[double]
    $cRng  = New-Object System.Collections.Generic.List[double]
    $cR    = New-Object System.Collections.Generic.List[double]
    $eProjBad = New-Object System.Collections.Generic.List[double]
    $aPsiBad  = New-Object System.Collections.Generic.List[double]
    $eAttBad  = New-Object System.Collections.Generic.List[double]
    $nBad = 0
    $nProjMeas = 0
    for ($k = 10; $k -lt $n; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if ($d.rev[$k] -ne 0) { continue }
        if ([math]::Abs($d.wheel_deg[$k]) -gt $MaxWheel) { continue }
        $i = $k - 5; $j = $k - 10
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $dn1 = ($d.lat[$k] - $d.lat[$i]) * $mm; $de1 = ($d.lon[$k] - $d.lon[$i]) * $mm * $cl
        $dn0 = ($d.lat[$i] - $d.lat[$j]) * $mm; $de0 = ($d.lon[$i] - $d.lon[$j]) * $mm * $cl
        $t1 = [math]::Atan2($de1, $dn1) * 180 / [math]::PI
        $t0 = [math]::Atan2($de0, $dn0) * 180 / [math]::PI
        if ([math]::Abs((Wrap180 ($t1 - $t0))) * 2 -gt $MaxTurn) { continue }
        $tr = Wrap360 $t1
        $ep = Wrap180 ($tr - $d.psi_deg[$k])
        $ePsi.Add($ep)
        $eAtt.Add((Wrap180 ($tr - (Wrap360 ($d.att_hdg_deg[$k] + $OFF)))))
        $rng = $d.proj_rng_m[$k]
        $ctk = $d.proj_ctk_m[$k]
        if ([double]::IsNaN($rng) -or [double]::IsNaN($ctk) -or $rng -lt $MinPath) { continue }
        $meas = Wrap360 ($d.psi_deg[$k] - 57.29577951308232 * [math]::Atan2($ctk, $rng))
        $erm = Wrap180 ($tr - $meas)
        $eProj.Add($erm)
        $cCtk.Add([math]::Abs($ctk)); $cRng.Add($rng); $cR.Add($d.proj_r_deg[$k])
        $nProjMeas++
        if ([math]::Abs($ep) -gt 4.0) { $nBad++; $eProjBad.Add($erm); $aPsiBad.Add([math]::Abs($ep)); $eAttBad.Add((Wrap180 ($tr - (Wrap360 ($d.att_hdg_deg[$k] + $OFF))))) }
    }
    if ($ePsi.Count -lt 30 -or $nProjMeas -lt 10) { Write-Host ("[skip] {0} - too few frames" -f $f.Name); continue }

    # projection health: the counters are monotonic since boot
    $dtAll = ($d.t_ms[$n - 1] - $d.t_ms[0]) / 1000.0
    $fixRate = ($d.fix_cnt[$n - 1] - $d.fix_cnt[0]) / $dtAll
    $updRate = ($d.proj_upd[$n - 1] - $d.proj_upd[0]) / $dtAll
    $projSrc = 0
    for ($k = 0; $k -lt $n; $k++) { if ([string]$d.str.src[$k] -eq 'proj') { $projSrc++ } }

    ''; '================ {0}   ({1} frames)' -f $f.Name, $n
    '   {0,-26} {1,8} {2,8} {3,8} {4,7}' -f 'quantity', 'p50', 'p10', 'p90', 'count'
    '   {0,-26} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'err_psi  = travel - psi',    (Pct $ePsi 0.5), (Pct $ePsi 0.1), (Pct $ePsi 0.9), $ePsi.Count
    '   {0,-26} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'err_att  = travel - (att+88)', (Pct $eAtt 0.5), (Pct $eAtt 0.1), (Pct $eAtt 0.9), $eAtt.Count
    '   {0,-26} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'err_proj = travel - proj_meas', (Pct $eProj 0.5), (Pct $eProj 0.1), (Pct $eProj 0.9), $eProj.Count
    ''
    '   DECISIVE SUBSET: |err_psi| > 4 deg  (n {0} of {1} frames with a projection measurement)' -f $nBad, $nProjMeas
    '     |err_psi| p50 {0,7:N2}  ->  |err_proj| p50 {1,7:N2}   |err_att| p50 {2,7:N2}' -f `
        (Pct $aPsiBad 0.5), (Pct $eProjBad 0.5), (Pct $eAttBad 0.5)
    '     err_proj p50 {0,7:N2}  p10 {1,7:N2}  p90 {2,7:N2}' -f (Pct $eProjBad 0.5), (Pct $eProjBad 0.1), (Pct $eProjBad 0.9)
    ''
    '   projection health: fix {0:N1}/s   proj_upd {1:N1}/s   src=proj {2:N0}% of frames' -f `
        $fixRate, $updRate, (100.0 * $projSrc / $n)
    '   |proj_ctk| p50 {0:N3} m  p90 {1:N3} m      proj_rng p50 {2:N2} m      proj_r  p50 {3:N2} deg' -f `
        (Pct $cCtk 0.5), (Pct $cCtk 0.9), (Pct $cRng 0.5), (Pct $cR 0.5)
}
