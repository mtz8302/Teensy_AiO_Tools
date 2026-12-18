param([string]$Filter = '2026-10-02 17-*', [double]$MinV = 1.0, [double]$Frac = 0.5)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# STALLED PUBLISHED POSITION: while the machine drives, AgOpenGPS receives a standing
# position. posStepPubM is only written when a new point was published, so a published
# step far below v*dt means "no new point went out".
#
#   stall(k) = v > MinV  AND  pub_step < Frac * v * dt
# Reports how often, how long in a row, and what the bridge flags said at the time.
# ---------------------------------------------------------------------------------
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    $n = $d.n; $stall = New-Object System.Collections.Generic.List[int]
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        if ($d.v_mps[$k] -le $MinV) { continue }
        if ($d.pub_step[$k] -lt ($Frac * $d.v_mps[$k] * $dt)) { $stall.Add($k) }
    }
    $runs = 0; $cur = 0; $maxRun = 0; $start = 0
    for ($k = 1; $k -le $n; $k++) {
        if (($k -lt $n) -and $stall.Contains($k)) { if ($cur -eq 0) { $start = $k }; $cur++; if ($cur -gt $maxRun) { $maxRun = $cur } }
        else { if ($cur -gt 0) { $runs++ }; $cur = 0 }
    }
    ''
    '== {0}   frames {1}' -f $f.Name, $n
    '   stalled published position: {0} frames while v>{1:N1} m/s, in {2} episodes, longest {3} frames ({4:N1} s = {5:N0} m driven)' -f `
        $stall.Count, $MinV, $runs, $maxRun, ($maxRun * 0.1), ($maxRun * 0.1 * $MinV)
    if ($stall.Count -gt 0) {
        '   at those frames: pfb {0} | publim {1} | fixQ {2} | posAge p50 {3:N0} ms | src {4}' -f `
            ((@($stall | ForEach-Object { [int]$d.pfb[$_] }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' '), `
            ((@($stall | ForEach-Object { [int]$d.publim[$_] }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' '), `
            ((@($stall | ForEach-Object { [int]$d.fixQ[$_] }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' '), `
            (Pct @($stall | ForEach-Object { $d.pos_age_ms[$_] }) 0.5), `
            ((@($stall | ForEach-Object { $d.str.src[$_] }) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
        ''
        '        t      v  hq fQ |  pubstep  v*dt   rawstep  pfb publim posAge  hdop  rej      src'
        foreach ($k in @($stall | Sort-Object { $d.t[$_] })) {
            '{0,8:N1} {1,5:N2} {2,3} {3,2} | {4,8:N3} {5,6:N3} {6,8:N3} {7,3} {8,6} {9,6:N0} {10,5:N2} {11,-7} {12}' -f `
                ($d.t[$k] / 1000.0), $d.v_mps[$k], $d.qf[$k], $d.fixQ[$k], $d.pub_step[$k], `
                ($d.v_mps[$k] * (($d.t[$k] - $d.t[$k - 1]) / 1000.0)), $d.raw_step[$k], `
                [int]$d.pfb[$k], [int]$d.publim[$k], $d.pos_age_ms[$k], $d.hdop[$k], $d.str.rej[$k], $d.str.src[$k]
        }
    }
}