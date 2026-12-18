param([string]$Filter = '2026-10-0*')
. "$PSScriptRoot\HrLog.ps1"
# Was an IMU actually present in a log, and did its yaw rate drive the model?
# Analysis only. The HR columns imu_flags / imu_q / imurate / yawbias answer it:
#   imu_flags bit0 = a fresh, valid IMU frame was available this frame,
#             bit1 = the offset-corrected IMU HEADING fed the filter,
#             bit2 = the IMU YAW RATE drove the model (HeadingBridge.cpp, imuRateActive),
#             bit3 = this IMU TYPE has no yaw rate (TM171) and useImuRate was ignored.
# This matters because a log with bit2 set cannot judge the OUTPUT stage: the rate lead
# then carries the IMU's rate (and with a BNO085 in RVC mode that "rate" is the
# reset-every-20-packets sawtooth of BNOAiOParser::getYawRate()).
#
#   .\imu_presence.ps1 -Filter '2026-10-01 20-*'
#   .\imu_presence.ps1 -Filter '2026-10-02*'
"{0,-50} {1,5} {2,8} {3,6} {4,6} {5,6} {6,6} {7,8} {8,9}  {9}" -f `
    'log','fr','imuq.med','ok','hdg','RATE','noRate','imurate.m','yawbias.m','verdict'
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 5) { continue }
    if ($null -eq $d.imu_flags) { "{0,-50} {1,5}   (no imu_flags column - build before 2026-09-29)" -f $f.Name, $d.n; continue }
    $n = $d.n; $b0 = 0; $b1 = 0; $b2 = 0; $b3 = 0
    $qs = @(); $rs = @(); $bs = @()
    for ($k = 0; $k -lt $n; $k++) {
        $fl = [int]$d.imu_flags[$k]
        if (($fl -band 1) -ne 0) { $b0++ }
        if (($fl -band 2) -ne 0) { $b1++ }
        if (($fl -band 4) -ne 0) { $b2++ }
        if (($fl -band 8) -ne 0) { $b3++ }
        $qs += $d.imu_q[$k]; $rs += [math]::Abs($d.imurate[$k]); $bs += $d.yawbias[$k]
    }
    $verd = 'no IMU'
    if ($b2 -gt 0) { $verd = 'IMU RATE drives the model' }
    elseif ($b0 -gt ($n * 0.5)) { $verd = 'IMU present, rate not used' }
    elseif ($b1 -gt 0) { $verd = 'IMU heading only' }
    elseif ($b3 -gt 0) { $verd = 'IMU type without yaw rate (TM171)' }
    "{0,-50} {1,5} {2,8:N0} {3,6} {4,6} {5,6} {6,6} {7,8:N2} {8,9:N2}  {9}" -f `
        $f.Name, $n, (Pct $qs 0.5), $b0, $b1, $b2, $b3, (Pct $rs 0.5), (Pct $bs 0.5), $verd
}
""
"RATE > 0 means those frames MUST be excluded (-ExclImuRate in replay_out.ps1) before the"
"output stage is judged - the rate LEAD is then the IMU's, not the kinematic model's."