param([string]$Log, [double]$T0 = 140.0, [double]$T1 = 175.0, [double]$MinV = 1.0)
# The frames where az_out moved but psi did not: is it the RATE LEAD (which comes
# from the model yaw rate = wheel angle / steer bias), while the wheel stands still?
# Columns: 11 wheel, 12 psi, 23 sc(scale), 24 slip, 44 imurate, 49 az_out,
#          53 sc_b (bias the model APPLIES), 54 mdev, 55 mgate, 56 yr, 57 wq
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$L = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; wheel = [double]$g[11]; psi = [double]$g[12]
            src = $g[15]; st = $g[16]; sc = [double]$g[23]; slip = [double]$g[24]
            az = [double]$g[49]; scb = [double]$g[53]; mdev = [double]$g[54]
            mgate = [int]$g[55]; yr = [double]$g[56]; wq = [double]$g[57]
            dAz = 0.0; dPsi = 0.0; dLead = 0.0; lead = 0.0; dWheel = 0.0
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
for ($i = 1; $i -lt $ROWS.Count; $i++) {
    $dt = $ROWS[$i].t - $ROWS[$i - 1].t
    if ($dt -le 0.02 -or $dt -gt 0.5) { $dt = 0.1 }
    $leadNow = (W (($ROWS[$i].psi - 90.0) - $ROWS[$i].az))
    $leadPrev = (W (($ROWS[$i - 1].psi - 90.0) - $ROWS[$i - 1].az))
    $ROWS[$i].lead = $leadNow
    $ROWS[$i].dAz = (W ($ROWS[$i].az - $ROWS[$i - 1].az)) / $dt * 0.1
    $ROWS[$i].dPsi = (W ($ROWS[$i].psi - $ROWS[$i - 1].psi)) / $dt * 0.1
    $ROWS[$i].dLead = (W ($leadNow - $leadPrev)) / $dt * 0.1
    $ROWS[$i].dWheel = ($ROWS[$i].wheel - $ROWS[$i - 1].wheel) / $dt * 0.1
}
# frames where the lead moved much more than psi -> the twitch is OURS (lead), not the receiver
$sel = $ROWS | Where-Object {
    $_.t -ge $T0 -and $_.t -le $T1 -and $_.v -ge $MinV -and
    [math]::Abs($_.dLead) -gt 0.8 -and ([math]::Abs($_.dLead) -gt 2.0 * [math]::Abs($_.dPsi))
} | Sort-Object -Property { [math]::Abs($_.dLead) } -Descending | Select-Object -First 18
Write-Host ("===== {0}   {1}...{2} s   frames where the LEAD moved but psi did not" -f (Split-Path $Log -Leaf), $T0, $T1)
Write-Host ("{0,7} {1,5} {2,7} {3,7} {4,7} {5,7} {6,6} {7,7} {8,7} {9,6} {10,6} {11,5} {12,5} {13}" -f `
    't', 'v', 'd_lead', 'lead', 'd_az', 'd_psi', 'yr', 'sc_b', 'mdev', 'wheel', 'dWhl', 'mg', 'wq', 'src/state')
foreach ($rw in $sel) {
    Write-Host ("{0,7:N1} {1,5:N2} {2,7:N2} {3,7:N2} {4,7:N2} {5,7:N2} {6,6:N1} {7,7:N1} {8,7:N2} {9,6:N1} {10,6:N2} {11,5} {12,5:N0} {13}" -f `
        $rw.t, $rw.v, $rw.dLead, $rw.lead, $rw.dAz, $rw.dPsi, $rw.yr, $rw.scb, $rw.mdev, $rw.wheel, $rw.dWheel, $rw.mgate, $rw.wq, ('{0}/{1}' -f $rw.src, $rw.st))
}
$all = @($ROWS | Where-Object { $_.t -ge $T0 -and $_.t -le $T1 -and $_.v -ge $MinV })
if ($all.Count -gt 0) {
    $qa = @($all | ForEach-Object { [math]::Abs($_.dAz) })
    $ql = @($all | ForEach-Object { [math]::Abs($_.dLead) })
    $qp = @($all | ForEach-Object { [math]::Abs($_.dPsi) })
    $qw = @($all | ForEach-Object { [math]::Abs($_.dWheel) })
    function P($a, [double]$p) { $s = @($a | Sort-Object); return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
    Write-Host ("  n={0}  |d_az| p90 {1:N2} max {2:N2}   |d_lead| p90 {3:N2} max {4:N2}   |d_psi| p90 {5:N2}   |d_wheel| p90 {6:N2} max {7:N2}" -f `
        $all.Count, (P $qa 0.9), ($qa | Measure-Object -Maximum).Maximum, (P $ql 0.9), ($ql | Measure-Object -Maximum).Maximum, `
        (P $qp 0.9), (P $qw 0.9), ($qw | Measure-Object -Maximum).Maximum)
}