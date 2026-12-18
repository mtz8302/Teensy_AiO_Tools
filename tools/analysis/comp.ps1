param([string]$Filter = '2026-10-03*', [string]$Group = 'hour')
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# WHO COMPENSATES WHAT - measured from the logs
#   sc        = status.steerScaleEstimate (the RLS estimate; Config::steerScale = 1.0
#               is what the model ACTUALLY uses while applyLearnedSteerScale = false)
#   sc_n      = samples behind the estimate;   sc_spread = its spread
#   bias_deg  = steerBiasDeg, the bridge's own wheel-angle bias state. It may only
#               move while the VWAS wheel quality is below wheelQualityLowPct (30)
#   wq        = the VWAS wheel-angle reliability handed to the bridge
#   mgate     = model gate active (R elevated because the model does not fit)
#   slip_deg  = sideSlipDeg, the measured path-vs-body offset the bridge removes
#   azimuth is published; AOG does the sidehill compensation itself from the roll.
# =================================================================================
foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.t_ms.Count -lt 300) { continue }
    $n = $d.t_ms.Count
    $sc = $d.sc; $wq = $d.wq; $bias = $d.bias_deg; $mg = $d.mgate; $sl = $d.slip_deg
    $scV = New-Object System.Collections.Generic.List[double]
    $wqV = New-Object System.Collections.Generic.List[double]
    $bV = New-Object System.Collections.Generic.List[double]
    $slV = New-Object System.Collections.Generic.List[double]
    $mgOn = 0; $wqLow = 0; $biasNZ = 0
    for ($k = 0; $k -lt $n; $k++) {
        if ($sc[$k] -ne 1.0) { $scV.Add($sc[$k]) }
        $wqV.Add($wq[$k])
        $bV.Add([math]::Abs($bias[$k]))
        $slV.Add($sl[$k])
        if ($mg[$k] -ge 0.5) { $mgOn++ }
        if ($wq[$k] -lt 30.0) { $wqLow++ }
        if ([math]::Abs($bias[$k]) -gt 0.01) { $biasNZ++ }
    }
    ''; '======== {0}   ({1} frames, v p50 {2:N2} m/s)' -f $f.Name, $n, (Pct $d.v_mps 0.5)
    '   steerScale estimate sc : p50 {0:N3}  min {1:N3}  max {2:N3}   ({3} frames != 1.0)' -f `
        (Pct $scV 0.5), (Pct $scV 0.0), (Pct $scV 1.0), $scV.Count
    '   sc_n p50 {0:N0}  max {1:N0}   sc_spread p50 {2:N4}   (applied: {3})' -f `
        (Pct $d.sc_n 0.5), (Pct $d.sc_n 1.0), (Pct $d.sc_spread 0.5), 'Config::steerScale = 1.000'
    '   wq p50 {0:N0}  min {1:N0}   below 30: {2:N1}% of frames' -f (Pct $wqV 0.5), (Pct $wqV 0.0), (100.0 * $wqLow / $n)
    '   steerBias |x| p50 {0:N3} max {1:N3}   non-zero {2:N1}%   (model gate on {3:N1}%)' -f `
        (Pct $bV 0.5), (Pct $bV 1.0), (100.0 * $biasNZ / $n), (100.0 * $mgOn / $n)
    '   sideSlip p50 {0:N2}  p10 {1:N2}  p90 {2:N2} deg' -f (Pct $slV 0.5), (Pct $slV 0.1), (Pct $slV 0.9)
}
