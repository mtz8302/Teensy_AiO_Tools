param([string]$Filter = '2026-10-02 17-*', [int]$Top = 12)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# POSITION path check - the operator reports position jumps in AOG (about half way in
# the first 2026-10-02 17-xx log, in the last third of the second).
#
# The decisive question: does AgOpenGPS receive a MOVING position while the machine
# drives? Measured directly, not via a derived column:
#   dRx      = distance between the two consecutive receiver positions in the log
#   exp      = v * dt                                  (what the machine must cover)
#   pubstep  = status.posStepPubM, the step of the PUBLISHED position
#   stale    = pubstep identical to the previous frame -> the bridge published nothing new
#              (posStepPubM is only written when a new point was published, so a repeated
#               value means "no new point", not "the tractor stood still")
#   pfb/publim = the bridge's own flags (fall-back active / projection published)
# ---------------------------------------------------------------------------------
function DistM($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    return [math]::Sqrt($mN * $mN + $mE * $mE)
}
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    $n = $d.n
    ''
    '================ {0}   frames {1}  cols {2}' -f $f.Name, $n, $d.names.Count
    # --- what R1 / R2 / R8 did, and the attitude quality -----------------------
    if ($null -ne $d.netclip) {
        $nc = @(); $op = @()
        for ($k = 0; $k -lt $n; $k++) {
            if ([int]$d.netclip[$k] -eq 1) { $nc += $k }
            if ($d.opp_yr[$k] -ne 0) { $op += $k }
        }
        '   R1 net clamp {0} frames ({1:N1} %) | R8 suppressed model {2} frames ({3:N1} %)' -f $nc.Count, (100.0 * $nc.Count / $n), $op.Count, (100.0 * $op.Count / $n)
        '   att_q (1 clean/0 degraded/-1 none)     : ' + ((@($d.att_q) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join '  ')
        '   out_snap (0 limited/1 snapped/2 normal) : ' + ((@($d.out_snap) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join '  ')
        $pa = @($d.psi_att | ForEach-Object { [math]::Abs($_) })
        '   |psi - attitude| p50 {0:N2} p90 {1:N2} p99 {2:N2} max {3:N2} deg' -f (Pct $pa 0.5), (Pct $pa 0.9), (Pct $pa 0.99), (($pa | Measure-Object -Maximum).Maximum)
        $daz = @(); for ($k = 1; $k -lt $n; $k++) { $daz += [math]::Abs((Wrap180 ($d.az_out[$k] - $d.az_out[$k - 1]))) }
        '   az_out step    p50 {0:N2} p90 {1:N2} p99 {2:N2} max {3:N2} deg' -f (Pct $daz 0.5), (Pct $daz 0.9), (Pct $daz 0.99), (($daz | Measure-Object -Maximum).Maximum)
        $sd = @($d.uni_hdgsd | Where-Object { $_ -gt 0 })
        '   uni_hdgsd      p50 {0:N2} p90 {1:N2} max {2:N1} deg' -f (Pct $sd 0.5), (Pct $sd 0.9), (($sd | Measure-Object -Maximum).Maximum)
        '   sources: ' + ((@($d.str.src) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
        '   rejects: ' + ((@($d.str.rej) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
    }
    $rows = New-Object System.Collections.Generic.List[object]
    $dRxE = @(); $pubE = @(); $stale = 0
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        $exp = $d.v_mps[$k] * $dt
        $dRx = (DistM $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
        $pub = $d.pub_step[$k]
        $isStale = ($pub -eq $d.pub_step[$k - 1])
        if ($isStale) { $stale++ }
        $dRxE += ($dRx - $exp)
        $pubE += ($pub - $exp)
        $rows.Add([pscustomobject]@{ t = ($d.t[$k] / 1000.0); v = $d.v_mps[$k]; hq = [int]$d.qf[$k]; fQ = [int]$d.fixQ[$k]; dRx = $dRx; exp = $exp; pub = $pub; ex = ($pub - $exp); stale = $isStale; pfb = [int]$d.pfb[$k]; lim = [int]$d.publim[$k]; raw = $d.raw_step[$k]; rej = $d.str.rej[$k]; src = $d.str.src[$k] })
    }
    $cnt = $rows.Count
    'frames used {0}; pub_step UNCHANGED in {1} frames ({2:N1} %)  -> no new point published to AOG' -f $cnt, $stale, (100.0 * $stale / [math]::Max(1, $cnt))
    'receiver position vs motion (dRx - v*dt) : p50 {0:N3} p90 {1:N3} max {2:N3} m' -f (Pct $dRxE 0.5), (Pct $dRxE 0.9), (($dRxE | Measure-Object -Maximum).Maximum)
    'published position vs motion (pub - v*dt): p50 {0:N3} p90 {1:N3} max {2:N3} m' -f (Pct $pubE 0.5), (Pct $pubE 0.9), (($pubE | Measure-Object -Maximum).Maximum)
    'pfb: {0}   publim: {1}' -f `
        ((@($rows | ForEach-Object { $_.pfb }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' '), `
        ((@($rows | ForEach-Object { $_.lim }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
    ''
    'worst {0} PUBLISHED position steps:' -f $Top
    '        t      v  hq fQ |   dRx    exp     pub    excess stale pfb publim  rawstep rej      src' -f $Top
    foreach ($r in @($rows | Sort-Object { -$_.ex } | Select-Object -First $Top)) {
        '{0,8:N1} {1,5:N2} {2,3} {3,2} | {4,6:N3} {5,6:N3} {6,7:N3} {7,8:N3} {8,5} {9,3} {10,6} {11,8:N3} {12,-7} {13}' -f `
            $r.t, $r.v, $r.hq, $r.fQ, $r.dRx, $r.exp, $r.pub, $r.ex, $r.stale, $r.pfb, $r.lim, $r.raw, $r.rej, $r.src
    }
}