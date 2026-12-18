param([string]$Filter = '2026-10-03*', [double]$MinV = 0.3, [switch]$Trace)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# WHAT DID THE REJECT COST?  (reject-reason breakdown of the heading sources)
#
# The 03.10 logs reject the dual-antenna attitude on RejectReason::BASELINE_LENGTH in
# ~100 % of the frames (|baseline_dev| ~16 % against a reference learned as 0.852 m,
# while the receiver solves 0.711 m ALL DAY - the geometry never changed). This script
# measures the price of that reject per reject-reason class:
#   dAtt  = |step of att_hdg_deg| / dt   (deg/s) - the attitude that was thrown away
#   dAz   = |step of az_out| / dt        (deg/s) - what went to AgOpenGPS instead
#   off   = |att_hdg_deg - (az_out + offset)| deg - how far the published heading was
#           from the receiver's own attitude on the same frame
#   clean = frames where the RECEIVER says the epoch is fine (qf 4, 0 < hdgSD <= 1.0,
#           >= 10 sats) but the bridge still rejected the attitude -> the gate, not the
#           receiver, is the outlier on those frames.
#   .\reject_cost.ps1 -Filter '2026-10-03*'
#   .\reject_cost.ps1 -Filter '2026-10-02 17-4*' -Trace
# ---------------------------------------------------------------------------------
function Ln($a) {
    if ($a.Count -eq 0) { return '       -        -        -' }
    return '{0,8:N2} {1,8:N2} {2,8:N2}' -f (Pct $a 0.5), (Pct $a 0.9), (($a | Measure-Object -Maximum).Maximum)
}

foreach ($f in (Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    if ($null -eq $d.str.rej) { continue }
    $n = $d.n
    $cls = @{}
    $offVals = New-Object System.Collections.Generic.List[double]
    for ($k = 1; $k -lt $n; $k++) {
        if ($d.qf[$k] -ne 4 -or $d.att_hdg_deg[$k] -le 0.0) { continue }
        $offVals.Add((Wrap180 ($d.att_hdg_deg[$k] - $d.az_out[$k])))
    }
    $off = if ($offVals.Count -gt 10) { Pct $offVals 0.5 } else { 0.0 }

    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        if ($d.v_mps[$k] -lt $MinV -or $d.att_hdg_deg[$k] -le 0.0) { continue }
        $r = $d.str.rej[$k]; if ([string]::IsNullOrEmpty($r) -or $r -eq 'none') { $r = '(accepted)' }
        if (-not $cls.ContainsKey($r)) {
            $cls[$r] = @{ att = @(); az = @(); off = @(); n = 0; clean = 0 }
        }
        $c = $cls[$r]
        $c.n++
        $c.att += ([math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1])))) / $dt
        $c.az += ([math]::Abs((Wrap180 ($d.az_out[$k] - $d.az_out[$k - 1])))) / $dt
        $c.off += ([math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.az_out[$k] - $off))))
        $sd = if ($null -ne $d.uni_hdgsd) { $d.uni_hdgsd[$k] } else { 0 }
        if ($r -ne '(accepted)' -and $sd -le 1.0 -and $sd -gt 0.0 -and $d.sats[$k] -ge 10) { $c.clean++ }
    }

    '================ {0}   frames {1}   att-az_out offset {2:N1} deg' -f $f.Name, $n, $off
    '   {0,-12} {1,6}   {2,-24} {3,-24} {4,-24} {5,7}' -f 'rej reason', 'n', 'dAtt p50/p90/max', 'dAz p50/p90/max', '|att-az| p50/90/max', 'clean'
    foreach ($k2 in ($cls.Keys | Sort-Object { -$cls[$_].n })) {
        $c = $cls[$k2]
        '   {0,-12} {1,6} {2} {3} {4} {5,7}' -f $k2, $c.n, (Ln $c.att), (Ln $c.az), (Ln $c.off), $c.clean
    }
    ''; '   (deg/s; dAtt = the DISCARDED attitude, dAz = what was published instead)'
    if ($Trace) {
        '   worst published steps together with the attitude of the SAME frame:'
        '        t   v    rej        | dAz  | dAtt | attHdg  az_out  psi'
        $idx = @(); for ($k = 1; $k -lt $n; $k++) {
            $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
            if ($dt -lt 0.05 -or $dt -gt 0.15 -or $d.v_mps[$k] -lt $MinV) { continue }
            $idx += $k
        }
        foreach ($k in @($idx | Sort-Object { -[math]::Abs((Wrap180 ($d.az_out[$_] - $d.az_out[$_ - 1]))) } | Select-Object -First 8)) {
            $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
            '   {0,7:N1} {1,4:N1} {2,-10} | {3,5:N1} | {4,5:N1} | {5,7:N1} {6,7:N1} {7,6:N1}' -f `
                ($d.t[$k] / 1000.0), $d.v_mps[$k], $d.str.rej[$k],
                (([math]::Abs((Wrap180 ($d.az_out[$k] - $d.az_out[$k - 1])))) / $dt),
                (([math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1])))) / $dt),
                $d.att_hdg_deg[$k], $d.az_out[$k], $d.psi_deg[$k]
        }
    }
}