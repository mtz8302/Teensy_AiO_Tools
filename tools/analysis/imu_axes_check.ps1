param([string]$Log = '2026-10-01 20-03 hof bäume mit imu.txt', [double]$BaseM = 0.72, [double]$LenTolM = 0.05,
      [int]$Win = 10)
. "$PSScriptRoot\HrLog.ps1"
# Is the BNO085 (RVC) usable as an independent reference for the UM982?  Analysis only.
# Reference = UM982 attitude restricted to CLEAN frames: qf=4, UNIHEADINGA stddev < 2 deg and
# baseline length within +-LenTolM of the mechanical value. Windows of $Win frames (1 s) in which
# EVERY frame is clean. Per window:
#   dAtt   = sum of wrapped att_hdg steps (receiver heading change)
#   dImu   = sum of wrapped steps of imu_hdg_raw (BNO yaw change)
#   gInt   = sum(imurate * dt)  (what HeadingBridge integrates as 'gyro')
#   dRollR / dRollI = change of receiver roll / BNO roll over the window (BNO roll wrapped to +-180)
$d = Read-HrLog (Join-Path (Get-Location) $Log)
$n = $d.n
if ($null -eq $d.uni_hdgsd) { "no UNIHEADINGA columns in this log"; return }
"== $Log  frames=$n"
function Clean($k) { return ($d.qf[$k] -eq 4 -and $d.uni_hdgsd[$k] -gt 0 -and $d.uni_hdgsd[$k] -lt 2.0 -and [math]::Abs($d.uni_len[$k]-$BaseM) -le $LenTolM) }
$cl = New-Object bool[] $n
$nc = 0
for ($k=0; $k -lt $n; $k++) { $cl[$k] = (Clean $k); if ($cl[$k]) { $nc++ } }
"clean UM982 frames: $nc / $n  ($([math]::Round(100.0*$nc/$n,1)) %)"
"uni_len on qf=4 frames: " + ((Stat (0..($n-1) | Where-Object { $d.qf[$_] -eq 4 -and $d.uni_len[$_] -gt 0 } | ForEach-Object { $d.uni_len[$_] }) | ForEach-Object { "p5 n/a p50 $([math]::Round($_.p50,3)) p90 $([math]::Round($_.p90,3)) p99 $([math]::Round($_.p99,3))" }))
# --- BNO yaw rate column: what is it? ---
$r = @($d.imurate | Where-Object { -not [double]::IsNaN($_) })
"imurate column: " + ((Stat $r | ForEach-Object { "p50 $([math]::Round($_.p50,2)) p90 $([math]::Round($_.p90,2)) p99 $([math]::Round($_.p99,1)) max $([math]::Round($_.max,0))" }))
"frames with |imurate| > 60 deg/s: $(@($r | Where-Object { [math]::Abs($_) -gt 60 }).Count) / $($r.Count)   (a 2.14 m tractor cannot rotate that fast)"
"yawbias column final/range: " + ((Stat $d.yawbias | ForEach-Object { "p50 $([math]::Round($_.p50,2)) min? max $([math]::Round($_.max,2))" }))
# --- BNO yaw derivative vs its own 'rate' ---
$dd = New-Object System.Collections.Generic.List[double]; $rr = New-Object System.Collections.Generic.List[double]
for ($k=1; $k -lt $n; $k++) {
    $dt = ($d.t[$k]-$d.t[$k-1])/1000.0
    if ($dt -lt 0.08 -or $dt -gt 0.12) { continue }
    $dd.Add((Wrap180 ($d.imu_hdg_raw[$k]-$d.imu_hdg_raw[$k-1]))/$dt); $rr.Add($d.imurate[$k])
}
"d(imu_hdg_raw)/dt (finite difference of the BNO yaw): " + ((Stat $dd | ForEach-Object { "p50 $([math]::Round($_.p50,2)) p90 $([math]::Round($_.p90,2)) p99 $([math]::Round($_.p99,1)) max $([math]::Round($_.max,0))" }))
# --- window regressions on clean windows ---
$W = New-Object System.Collections.Generic.List[object]
for ($i=0; $i+$Win -lt $n; $i+=$Win) {
    $j = $i+$Win; $ok = $true
    for ($k=$i; $k -le $j; $k++) { if (-not $cl[$k]) { $ok=$false; break } }
    if (-not $ok) { continue }
    $dt = ($d.t[$j]-$d.t[$i])/1000.0
    if ($dt -lt 0.9 -or $dt -gt 1.2) { continue }
    $da=0.0; $di=0.0; $gi=0.0
    for ($k=$i+1; $k -le $j; $k++) {
        $da += Wrap180 ($d.att_hdg_deg[$k]-$d.att_hdg_deg[$k-1])
        $di += Wrap180 ($d.imu_hdg_raw[$k]-$d.imu_hdg_raw[$k-1])
        $gi += $d.imurate[$k]*($d.t[$k]-$d.t[$k-1])/1000.0
    }
    $W.Add([pscustomobject]@{ da=$da; di=$di; gi=$gi; dr=(Wrap180 ($d.roll_deg[$j]-$d.roll_deg[$i])); dri=(Wrap180 ($d.imu_roll[$j]-$d.imu_roll[$i]));
        v=$d.v_mps[$i]; wheel=$d.wheel_deg[$i] })
}
"clean 1 s windows: $($W.Count)"
function Reg($xs, $ys) {
    $n2=$xs.Count; if ($n2 -lt 5) { return 'n<5' }
    $mx=($xs|Measure-Object -Average).Average; $my=($ys|Measure-Object -Average).Average
    $sxy=0.0;$sxx=0.0;$syy=0.0
    for($q=0;$q -lt $n2;$q++){ $sxy+=($xs[$q]-$mx)*($ys[$q]-$my); $sxx+=($xs[$q]-$mx)*($xs[$q]-$mx); $syy+=($ys[$q]-$my)*($ys[$q]-$my) }
    if ($sxx -le 0 -or $syy -le 0) { return 'degenerate' }
    "slope {0,7:N3}  corr {1,6:N3}  n={2}" -f ($sxy/$sxx), ($sxy/[math]::Sqrt($sxx*$syy)), $n2
}
if ($W.Count -ge 5) {
    $turn = @($W | Where-Object { [math]::Abs($_.da) -gt 3 })
    "windows with |dAtt| > 3 deg (real turning): $($turn.Count)"
    "BNO yaw change  vs UM982 heading change : " + (Reg ($W|%{$_.da}) ($W|%{$_.di}))
    "  (turning windows only)                : " + (Reg ($turn|%{$_.da}) ($turn|%{$_.di}))
    "BNO 'imurate' integral vs UM982 heading : " + (Reg ($W|%{$_.da}) ($W|%{$_.gi}))
    "  (turning windows only)                : " + (Reg ($turn|%{$_.da}) ($turn|%{$_.gi}))
    "BNO roll change vs UM982 roll change    : " + (Reg ($W|%{$_.dr}) ($W|%{$_.dri}))
    "BNO roll change vs UM982 HEADING change : " + (Reg ($W|%{$_.da}) ($W|%{$_.dri}))
    "BNO roll change vs |wheel|*sign (tilt coupling check): " + (Reg ($W|%{$_.wheel}) ($W|%{$_.dri}))
}
"IMU roll level: p5 $([math]::Round((Pct $d.imu_roll 0.05),1))  p50 $([math]::Round((Pct $d.imu_roll 0.5),1))  p95 $([math]::Round((Pct $d.imu_roll 0.95),1))   | receiver roll p5 $([math]::Round((Pct $d.roll_deg 0.05),1)) p50 $([math]::Round((Pct $d.roll_deg 0.5),1)) p95 $([math]::Round((Pct $d.roll_deg 0.95),1))"
