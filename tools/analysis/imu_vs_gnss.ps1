param([string]$Log = '2026-10-01 20-03 hof bäume mit imu.txt', [double]$SpikeDeg = 2.5, [double]$MinV = 0.3,
      [double]$T0 = -1, [double]$T1 = -1)
. "$PSScriptRoot\HrLog.ps1"
# Cross-check of the RAW receiver attitude (att_hdg_deg, roll_deg) against the BNO085-RVC gyro/roll.
# Nothing here uses psi/az_out, so it judges the SENSORS, not the filter.
#   resid_k = wrap(att_k - att_{k-1}) - imurate_k * dt        (deg per frame; 0 = receiver and gyro agree)
#   spike   = |wrap(att_k - att_{k-1})| > SpikeDeg AND |resid_k| > SpikeDeg
# Then the quality fields are tested as DETECTORS of such frames: does uni_hdgsd / baseline length / qf /
# hdop / roll / sats separate spike frames from clean frames?  (AUC-like separation: median/p90 per class)
$d = Read-HrLog (Join-Path (Get-Location) $Log)
$n = $d.n
$hasUni = ($null -ne $d.uni_hdgsd)
"== $Log  frames=$n  uni=$hasUni"
if ($null -ne $d.imu_flags) {
    "imu_flags: " + (($d.imu_flags | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join '  ') + "   (bit0 ok, bit1 hdg fed filter, bit2 rate drives model, bit3 rate unsupported)"
    "imu_q   : " + (($d.imu_q | Group-Object | Sort-Object Count -Descending | Select-Object -First 4 | ForEach-Object { "$($_.Name):$($_.Count)" }) -join '  ')
    "imu_age : " + ((Stat $d.imu_age_ms | ForEach-Object { "p50 $($_.p50) p99 $($_.p99) max $($_.max)" }))
}
$idx = New-Object System.Collections.Generic.List[int]
for ($k = 1; $k -lt $n; $k++) {
    $ts = $d.t[$k]/1000.0
    if ($T0 -ge 0 -and ($ts -lt $T0 -or $ts -gt $T1)) { continue }
    $idx.Add($k)
}
$res = New-Object System.Collections.Generic.List[object]
foreach ($k in $idx) {
    $dt = ($d.t[$k]-$d.t[$k-1])/1000.0
    if ($dt -lt 0.05 -or $dt -gt 0.25) { continue }
    if ($d.qf[$k] -eq 0 -or $d.qf[$k-1] -eq 0) { continue }           # zeroed sentences are a different failure
    if ($d.v_mps[$k] -lt $MinV) { continue }
    if (($d.imu_flags[$k] % 2) -ne 1) { continue }                    # IMU must be fresh/ok
    $da = Wrap180 ($d.att_hdg_deg[$k]-$d.att_hdg_deg[$k-1])
    $gy = $d.imurate[$k]*$dt
    $r = $da - $gy
    $row = [ordered]@{ t=$d.t[$k]/1000.0; v=$d.v_mps[$k]; da=$da; gy=$gy; r=$r; qf=$d.qf[$k]; sats=$d.sats[$k]; hdop=$d.hdop[$k]; roll=$d.roll_deg[$k]
        droll=($d.roll_deg[$k]-$d.roll_deg[$k-1]); iroll=$d.imu_roll[$k]; fixQ=$d.fixQ[$k]; wheel=$d.wheel_deg[$k] }
    if ($hasUni) { $row.hsd=$d.uni_hdgsd[$k]; $row.len=$d.uni_len[$k]; $row.psd=$d.uni_ptchsd[$k]; $row.uh=$d.uni_hdg[$k]; $row.up=$d.uni_pitch[$k] }
    $res.Add([pscustomobject]$row)
}
"usable frame pairs: $($res.Count)"
if ($res.Count -lt 50) { return }
$ar = @($res | ForEach-Object { [math]::Abs($_.r) })
"-- |att step - gyro step| per 100 ms (deg): "
Stat $ar | Format-Table -AutoSize | Out-String -Width 200
$sp = @($res | Where-Object { [math]::Abs($_.da) -gt $SpikeDeg -and [math]::Abs($_.r) -gt $SpikeDeg })
"spike frames (|dAtt|>$SpikeDeg and |resid|>$SpikeDeg): $($sp.Count)  = $([math]::Round(1000.0*$sp.Count/$res.Count,1)) per 1000 frames"
# run length of spike clusters (adjacent logged frames)
$cl = 0; $last = -9; $runs = New-Object System.Collections.Generic.List[int]; $cur = 0
foreach ($s in $sp) { if (($s.t - $last) -lt 0.35) { $cur++ } else { if ($cur -gt 0) { $runs.Add($cur) }; $cur = 1 }; $last = $s.t }
if ($cur -gt 0) { $runs.Add($cur) }
"spike clusters: $($runs.Count)  run length 1: $(@($runs | Where-Object {$_ -eq 1}).Count)  2-3: $(@($runs | Where-Object {$_ -ge 2 -and $_ -le 3}).Count)  >3: $(@($runs | Where-Object {$_ -gt 3}).Count)"
$cleanF = @($res | Where-Object { [math]::Abs($_.r) -le 1.0 })
function Cmp($name, $sel, $clean) {
    $a = Stat ($sel   | ForEach-Object { $_.$name }); $b = Stat ($clean | ForEach-Object { $_.$name })
    "{0,-8} spike: p50 {1,8:N3} p90 {2,8:N3} | clean(|r|<=1): p50 {3,8:N3} p90 {4,8:N3} p99 {5,8:N3}" -f $name,$a.p50,$a.p90,$b.p50,$b.p90,$b.p99
}
if ($sp.Count -ge 5) {
    "-- quality fields: spike frames vs clean frames (can any of them DETECT the spike?) --"
    Cmp 'sats' $sp $cleanF; Cmp 'hdop' $sp $cleanF; Cmp 'roll' $sp $cleanF; Cmp 'droll' $sp $cleanF; Cmp 'v' $sp $cleanF
    if ($hasUni) { Cmp 'hsd' $sp $cleanF; Cmp 'psd' $sp $cleanF; Cmp 'len' $sp $cleanF }
    "qf of spike frames: " + (($sp | Group-Object qf | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ') + "   qf of clean: " + (($cleanF | Group-Object qf | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
}
"-- roll: receiver vs IMU (gravity) --"
$dr = @($res | ForEach-Object { $_.roll - $_.iroll })
"receiver roll - IMU roll: " + ((Stat $dr | ForEach-Object { "mean $([math]::Round($_.mean,2)) sd $([math]::Round($_.sd,2)) p50 $([math]::Round($_.p50,2)) p99 $([math]::Round($_.p99,2)) max $([math]::Round($_.max,2))" }))
$bigroll = @($res | Where-Object { [math]::Abs($_.roll) -gt 10 })
"frames with |receiver roll| > 10 deg: $($bigroll.Count) ;  of these |IMU roll| > 10: $(@($bigroll | Where-Object { [math]::Abs($_.iroll) -gt 10 }).Count)"
"IMU roll: p1 $([math]::Round((Pct ($res|%{$_.iroll}) 0.01),1)) p99 $([math]::Round((Pct ($res|%{$_.iroll}) 0.99),1)) ;  receiver roll p1 $([math]::Round((Pct ($res|%{$_.roll}) 0.01),1)) p99 $([math]::Round((Pct ($res|%{$_.roll}) 0.99),1))"
if ($hasUni) {
    "-- UNIHEADINGA --"
    "uni_hdgsd (deg): " + ((Stat ($res|%{$_.hsd}) | ForEach-Object { "p50 $($_.p50) p90 $($_.p90) p99 $($_.p99) max $($_.max)" }))
    "uni_len (m)   : " + ((Stat ($res|%{$_.len}) | ForEach-Object { "mean $([math]::Round($_.mean,4)) sd $([math]::Round($_.sd,4)) p1 $([math]::Round((Pct ($res|%{$_.len}) 0.01),3)) p99 $([math]::Round($_.p99,3))" }))
    $ah = @($res | ForEach-Object { [math]::Abs((Wrap180 ($_.uh - ($d.att_hdg_deg[0]*0 + 0)))) })
}
