param([string]$Pattern = '2026-10-01 20-15*', [double]$T0 = 90.0, [double]$T1 = 99.0, [int]$Every = 1)
. "$PSScriptRoot\HrLog.ps1"
# Frame-by-frame dump of one episode: raw attitude vs filter vs what AOG gets, plus every quality field.
$f = Get-ChildItem -File -Filter "$Pattern.txt" | Select-Object -First 1
$d = Read-HrLog $f.FullName
$hasUni = ($null -ne $d.uni_hdgsd)
"== $($f.Name)   az_out is what AOG gets ; truth(body)=att+90 ; psi=filter ; yr=model yaw rate ; rl_clip=rate limiter"
"   t     v   qf fQ sat  att   roll  | psi-(att+90) az_out-att  yr   wheel | src/state/rej                  | gain innov mR  sig | uniLen hdgSd ptchSd hdop"
for ($k=0; $k -lt $d.n; $k++) {
    $ts = $d.t[$k]/1000.0
    if ($ts -lt $T0 -or $ts -gt $T1 -or ($k % $Every) -ne 0) { continue }
    $pe = Wrap180 ($d.psi_deg[$k] - ($d.att_hdg_deg[$k]+90))
    $ae = Wrap180 ($d.az_out[$k] - $d.att_hdg_deg[$k])
    $u = if ($hasUni) { "{0,5:N2} {1,6:N1} {2,6:N1}" -f $d.uni_len[$k],$d.uni_hdgsd[$k],$d.uni_ptchsd[$k] } else { 'n/a' }
    "{0,7:N1} {1,4:N1} {2,2} {3,2} {4,3} {5,6:N1} {6,6:N1} | {7,7:N1} {8,7:N1} {9,6:N1} {10,5:N1} | {11,-8}/{12,-6}/{13,-7} | {14,4:N2} {15,6:N1} {16,4:N1} {17,4:N1} | {18} {19,4:N1}" -f $ts,$d.v_mps[$k],$d.qf[$k],$d.fixQ[$k],$d.sats[$k],$d.att_hdg_deg[$k],$d.roll_deg[$k],$pe,$ae,$d.yr[$k],$d.wheel_deg[$k],$d.str.src[$k],$d.str.state[$k],$d.str.rej[$k],$d.gain[$k],$d.innov[$k],$d.meas_r[$k],$d.sigma_deg[$k],$u,$d.hdop[$k]
}
