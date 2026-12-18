param([string]$Pattern = '2026-10-01 20-15*', [double]$T0 = 60.0, [double]$T1 = 100.0, [int]$Every = 5)
. "$PSScriptRoot\HrLog.ps1"
# Why does a clean attitude not pull psi?  Filter internals per frame:
#   gain (effective K after the rate limit), rl_allowed (deg/s), rl_clip, meas_r, sigma, baseline gate, wheel, yr, wq, mgate
$f = Get-ChildItem -File -Filter "$Pattern.txt" | Select-Object -First 1
$d = Read-HrLog $f.FullName
"== $($f.Name)"
"   t     v  qf | psi-(att+90) | gain  innov  rl_allow clip  meas_r sigma | baseM  basedev% rej      | wheel   yr  wq mgate sc    sc_b | state/src"
for ($k=0; $k -lt $d.n; $k++) {
    $ts = $d.t[$k]/1000.0
    if ($ts -lt $T0 -or $ts -gt $T1 -or ($k % $Every) -ne 0) { continue }
    $pe = Wrap180 ($d.psi_deg[$k] - ($d.att_hdg_deg[$k]+90))
    "{0,7:N1} {1,4:N1} {2,2} | {3,7:N1} | {4,5:N2} {5,6:N1} {6,6:N1} {7,3} {8,6:N1} {9,5:N1} | {10,5:N2} {11,6:N1} {12,-7} | {13,5:N1} {14,5:N1} {15,3} {16,2} {17,4:N2} {18,5:N1} | {19}/{20}" -f $ts,$d.v_mps[$k],$d.qf[$k],$pe,$d.gain[$k],$d.innov[$k],$d.rl_allowed[$k],$d.rl_clip[$k],$d.meas_r[$k],$d.sigma_deg[$k],$d.baseline_m[$k],$d.baseline_dev_pct[$k],$d.str.rej[$k],$d.wheel_deg[$k],$d.yr[$k],$d.wq[$k],$d.mgate[$k],$d.sc[$k],$d.sc_b[$k],$d.str.state[$k],$d.str.src[$k]
}
