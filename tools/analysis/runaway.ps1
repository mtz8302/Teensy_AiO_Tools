param([string]$Pattern = '2026-10-01 20-15*', [double]$Thr = 20.0, [double]$L = 2.14)
. "$PSScriptRoot\HrLog.ps1"
# "psi runs away from a good attitude" - what drives it?  Frames: qf=4, v>1, |psi - (att+90)| > Thr.
#   yr_wheel = 57.3*v*tan(wheel)/L   what the wheel-angle model WOULD give
#   yr       = what the firmware logged as model yaw rate (imu rate if bit2 of imu_flags, else wheel model)
#   corr     = what the filter applied per frame = gain*innov (deg per 100 ms frame)  vs  allowed rate * 0.1 s
$f = Get-ChildItem -File -Filter "$Pattern.txt" | Select-Object -First 1
$d = Read-HrLog $f.FullName
$n = $d.n; $hasImu = ($null -ne $d.imu_flags)
$sel = New-Object System.Collections.Generic.List[int]
$tot = 0
for ($k=0;$k -lt $n;$k++) {
    if ($d.qf[$k] -ne 4 -or $d.v_mps[$k] -lt 1.0) { continue }
    $tot++
    $e = [math]::Abs((Wrap180 ($d.psi_deg[$k] - ($d.att_hdg_deg[$k]+90))))
    if ($e -gt $Thr) { $sel.Add($k) }
}
"== $($f.Name)  frames qf=4,v>1: $tot ; with |psi-att| > $Thr deg: $($sel.Count) ($([math]::Round(100.0*$sel.Count/[math]::Max(1,$tot),1)) %)"
if ($sel.Count -lt 5) { return }
$ywh = @(); $yr = @(); $rate = @(); $gain = @(); $app = @(); $lim = @(); $clip = 0; $imuOn = 0; $lv = 0
foreach ($k in $sel) {
    $ywh += (57.29578*$d.v_mps[$k]*[math]::Tan($d.wheel_deg[$k]*[math]::PI/180)/$L)
    $yr += $d.yr[$k]
    if ($hasImu -and (([int]$d.imu_flags[$k] -band 4) -ne 0)) { $imuOn++ }
    $app += [math]::Abs($d.gain[$k]*$d.innov[$k]); $lim += $d.rl_allowed[$k]*0.1
    if ($d.rl_clip[$k] -eq 1) { $clip++ }
    if ($d.str.state[$k] -eq 'LIVE') { $lv++ }
}
"state LIVE: $lv / $($sel.Count) ; rate limiter clipping: $clip ; IMU rate driving the model (imu_flags bit2): $imuOn"
"|yr| logged         : " + ((Stat ($yr|%{[math]::Abs($_)}) | %{ "p50 $([math]::Round($_.p50,1)) p90 $([math]::Round($_.p90,1)) deg/s" }))
"|yr| wheel model    : " + ((Stat ($ywh|%{[math]::Abs($_)}) | %{ "p50 $([math]::Round($_.p50,1)) p90 $([math]::Round($_.p90,1)) deg/s" }))
"applied correction per 100 ms frame (gain*innov) : " + ((Stat $app | %{ "p50 $([math]::Round($_.p50,3)) p90 $([math]::Round($_.p90,3)) max $([math]::Round($_.max,2)) deg" }))
"limit if allowed*0.1 s (design intent, filter_compare / doc 31l): " + ((Stat $lim | %{ "p50 $([math]::Round($_.p50,2)) p90 $([math]::Round($_.p90,2)) deg" }))
"limit if allowed*0.01 s (what the code computes, lastDtS): " + ((Stat ($lim|%{$_*0.1}) | %{ "p50 $([math]::Round($_.p50,3)) p90 $([math]::Round($_.p90,3)) deg" }))
"=> correction capacity in deg/s (10 frames/s): code ~ $([math]::Round(10*(Stat ($lim|%{$_*0.1})).p50,2)) ; intent ~ $([math]::Round(10*(Stat $lim).p50,1))   vs logged model drift |yr| p50 $([math]::Round((Stat ($yr|%{[math]::Abs($_)})).p50,1))"
