param([string]$Filter = '2026-10-03*16-*')
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# WHERE DOES sideSlipDeg COME FROM - reference error or curve lag?
# ---------------------------------------------------------------------------------
# HeadingBridge learns   slip += alpha * ((psi - cogMeas) - slip)   (only while the
# attitude is trusted, v > 1 m/s, cogValid, p11 < 9)   and then applies it to the SAME
# COG (cpp:3360) and to the fix-to-fix (cpp:3329). So if slip is really only absorbing
# a CONSTANT body-vs-path reference error, the fusion can never see that error again.
#
# Two candidate mechanisms, separated here WITHOUT a build and WITHOUT a drive:
#   A  constant reference error (antenna baseline / mount offset)
#      -> psi - cog is CONSTANT AND |wheel| does not matter
#   B  the COG is a circular average over up to 8 samples (~0.8 s); on a curve it LAGS
#      -> psi - cog flips SIGN with the turn direction (wheel > 0 vs wheel < 0)
#   C  physical side slip, grows with v
#      -> psi - cog grows with speed on STRAIGHT frames
# =================================================================================
foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.t_ms.Count -lt 300) { continue }
    $n = $d.t_ms.Count
    $st = New-Object System.Collections.Generic.List[double]   # straight  |wheel| <= 2
    $tr = New-Object System.Collections.Generic.List[double]   # turn right wheel > 5
    $tl = New-Object System.Collections.Generic.List[double]   # turn left  wheel < -5
    $slipV = New-Object System.Collections.Generic.List[double]
    $vB = New-Object System.Collections.Generic.List[double]
    $ta = New-Object System.Collections.Generic.List[double]
    $nGate = 0
    $has = @($d.PSObject.Properties.Name)
    $canTA = ($has -contains 'travel') -and ($has -contains 'az_out')
    $canDir = ($has -contains 'rev') -and ($has -contains 'dirchg')
    for ($k = 0; $k -lt $n; $k++) {
        if ($d.cog_ok[$k] -lt 0.5) { continue }
        if ($d.v_mps[$k] -le 1.0) { continue }
        # The COG is only a reference when the fix itself is RTK fixed; under the trees
        # a float fix produces a bouncing course and 60...180 deg outliers.
        if ($d.fixQ[$k] -lt 4.0) { continue }
        # Reverse / direction-change frames are excluded: psi points along the vehicle
        # FRONT axis, the COG along the motion, so while reversing they differ by ~180.
        if ($canDir -and (($d.rev[$k] -ge 0.5) -or ($d.dirchg[$k] -ge 0.5))) { continue }
        $err = (Wrap180 ($d.psi_deg[$k] - $d.cog_deg[$k]))
        if ([double]::IsNaN($err)) { continue }
        $nGate++
        $w = $d.wheel_deg[$k]
        if ($w -gt 5.0) { $tr.Add($err) } elseif ($w -lt -5.0) { $tl.Add($err) } elseif ([math]::Abs($w) -le 2.0) { $st.Add($err) }
        $slipV.Add($d.slip_deg[$k])
        $vB.Add($err)
        if ($canTA -and $d.str.state[$k] -eq 'LIVE') { $ta.Add((Wrap180 ($d.travel[$k] - $d.az_out[$k]))) }
    }
    if ($nGate -lt 100) { continue }
    ''; '======== {0}   ({1} cols, gate frames return/straight only: {2})' -f $f.Name, $d.names.Count, $nGate
    '   psi - cog :  STRAIGHT (|w|<=2) p50 {0,6:N2}  p10 {1,6:N2}  p90 {2,6:N2}  n {3}' -f `
        (Pct $st 0.5), (Pct $st 0.1), (Pct $st 0.9), $st.Count
    '                TURN RIGHT (w>5) p50 {0,6:N2}  n {1}' -f (Pct $tr 0.5), $tr.Count
    '                TURN LEFT (w<-5) p50 {0,6:N2}  n {1}' -f (Pct $tl 0.5), $tl.Count
    $lagSig = (Pct $tr 0.5) - (Pct $tl 0.5)
    '   -> curve-lag signature (right - left) = {0:N2} deg   [B: large, A: ~0]' -f $lagSig
    $slipEnd = 0.0
    if ($slipV.Count -gt 10) { $slipEnd = $slipV[$slipV.Count - 1] }
    '   slip_deg   p50 {0,6:N2}  first {1,6:N2}  last {2,6:N2}   [A: = STRAIGHT psi-cog]' -f `
        (Pct $slipV 0.5), $slipV[0], $slipEnd
    '   travel - az_out (LIVE only) p50 {0,6:N2}  p10 {1,6:N2}  p90 {2,6:N2}  n {3}' -f `
        (Pct $ta 0.5), (Pct $ta 0.1), (Pct $ta 0.9), $ta.Count
    # C: speed dependence on STRAIGHT frames only
    $sLo = New-Object System.Collections.Generic.List[double]
    $sHi = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $n; $k++) {
        if ($d.cog_ok[$k] -lt 0.5 -or [math]::Abs($d.wheel_deg[$k]) -gt 2.0) { continue }
        if ($d.v_mps[$k] -le 1.0 -or $d.fixQ[$k] -lt 4.0) { continue }
        if ($canDir -and (($d.rev[$k] -ge 0.5) -or ($d.dirchg[$k] -ge 0.5))) { continue }
        if ($d.v_mps[$k] -lt 3.0) { $sLo.Add((Wrap180 ($d.psi_deg[$k] - $d.cog_deg[$k]))) }
        else { $sHi.Add((Wrap180 ($d.psi_deg[$k] - $d.cog_deg[$k]))) }
    }
    '   speed test (straight only): v<3 -> {0,6:N2} (n {1})   v>=3 -> {2,6:N2} (n {3})   [C: grows]' -f `
        (Pct $sLo 0.5), $sLo.Count, (Pct $sHi 0.5), $sHi.Count
}
