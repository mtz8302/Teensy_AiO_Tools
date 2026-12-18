param([string]$Filter = '*', [double]$Thresh = 30.0, [int]$Ctx = 2)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# WHY THE RECEIVER HEADING LOOKS UNSTABLE.
# uni_hdgsd is the UM982's own heading standard deviation. A p50 below 1 deg with a max
# of thousands of degrees is not receiver behaviour - a standard deviation cannot reach
# 2856 deg. Either we read the wrong field or the value is stale while no new
# UNIHEADINGA payload arrives. This dumps the frames around the worst SD together with
# everything needed to tell the two apart:
#   uni_len   payload length - 0 means NO fresh sentence arrived, so uni_* is stale
#   uni_hdg   heading the bridge consumes      cog_deg  receiver COG (the other source)
#   psi_deg   bridge output   psi_att / att_hdg  the attitude, for comparison
#   src / rej TEXT columns ("cog", "baseLen", ...) - never cast them to int
# and finally the largest az_out steps, which separate a wobbling heading from real
# steering: quiet wheel_deg + moving az_out == the heading wobbles and the AOG tractor
# icon turns with it.
# ---------------------------------------------------------------------------------
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 30) { continue }
    $n = $d.n
    ''
    '== {0}   frames {1}  cols {2}' -f $f.Name, $n, $d.names.Count

    $hit = New-Object System.Collections.Generic.List[int]
    for ($k = 0; $k -lt $n; $k++) { if ($d.uni_hdgsd[$k] -gt $Thresh) { $hit.Add($k) } }
    $all = @($d.uni_hdgsd | ForEach-Object { [math]::Abs($_) } | Sort-Object)
    '   frames with uni_hdgsd > {0} deg: {1} ({2:N1} %)' -f $Thresh, $hit.Count, (100.0 * $hit.Count / $n)
    if ($all.Count -gt 5) {
        '   uni_hdgsd p50 {0:N2} p90 {1:N2} p99 {2:N1} max {3:N1}   |   uni_len p50 {4:N0} min {5:N0} max {6:N0}' -f `
            $all[[int](0.50 * $all.Count)], $all[[int](0.90 * $all.Count)], $all[[int](0.99 * $all.Count)], $all[-1], `
            ($d.uni_len | Sort-Object | Select-Object -Index ([int](0.5 * $n))), ($d.uni_len | Measure-Object -Minimum).Minimum, ($d.uni_len | Measure-Object -Maximum).Maximum
    }
    $bad = New-Object System.Collections.Generic.List[int]
    foreach ($k in $hit) { for ($w = [math]::Max(0, $k - $Ctx); $w -le [math]::Min($n - 1, $k + $Ctx); $w++) { if (-not $bad.Contains($w)) { $bad.Add($w) } } }
    if ($bad.Count -gt 0) {
        ''
        '        t    qf sats hdop | uni_len   uni_hdgsd  uni_hdg |   cog    psi  psi_att  att_hdg | snap  src       rej'
        $prev = -99
        foreach ($k in @($bad)) {
            if (($k - $prev) -gt 1) { '        ...' }
            $prev = $k
            $fq = [int]($d.qf[$k]); $fl = [int]($d.uni_len[$k]); $fs = [int]($d.out_snap[$k])
            $src = [string]($d.str.src[$k]); $rej = [string]($d.str.rej[$k])
            '{0,8:N1} {1,4} {2,4:N0} {3,5:N1} | {4,7} {5,10:N1} {6,9:N2} | {7,6:N1} {8,6:N1} {9,7:N2} {10,8:N2} | {11,4} {12,-9} {13,-9}' -f `
                ($d.t[$k] / 1000.0), $fq, $d.sats[$k], $d.hdop[$k], $fl, $d.uni_hdgsd[$k], $d.uni_hdg[$k], `
                $d.cog_deg[$k], $d.psi_deg[$k], $d.psi_att[$k], $d.att_hdg_deg[$k], $fs, $src, $rej
        }
    }

    ''
    '   largest az_out steps - wobble from the heading, or real steering?'
    $steps = New-Object System.Collections.Generic.List[object]
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        # the frame index travels WITH the value: a positional index would be wrong
        # as soon as one frame is skipped for a bad dt
        $steps.Add([pscustomobject]@{ k = $k; step = [math]::Abs((Wrap180 ($d.az_out[$k] - $d.az_out[$k - 1]))) })
    }
    #        t     v |  azstep  psi    cog  att | wheel  tgt  steerChg | snap lim clip src
    foreach ($e in @($steps | Sort-Object { -$_.step } | Select-Object -First 15)) {
        $k = $e.k
        $dw = $d.wheel_deg[$k] - $d.wheel_deg[$k - 1]
        '{0,7:N1} {1,5:N2} | {2,7:N2} {3,6:N1} {4,6:N1} {5,6:N1} | {6,6:N1} {7,6:N1} {8,8:N2} | {9,4:N0} {10,3:N0} {11,4:N0} {12}' -f `
            ($d.t[$k] / 1000.0), $d.v_mps[$k], $e.step, $d.psi_deg[$k], $d.cog_deg[$k], $d.att_hdg_deg[$k], `
            $d.wheel_deg[$k], $d.aog_tgt_deg[$k], $dw, $d.out_snap[$k], $d.out_lim[$k], $d.netclip[$k], $d.str.src[$k]
    }
}