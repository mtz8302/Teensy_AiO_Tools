param([string]$Log = '2026-10-03 12-52 bäume 20s.txt')
. "$PSScriptRoot\HrLog.ps1"
# Reconstruct the learned baseline reference the gate used, per frame, and show the
# FIRST frames of the run - that is where the reference is learned (HeadingBridge.cpp:584).
$d = Read-HrLog (Join-Path (Split-Path $PSScriptRoot -Parent | Split-Path -Parent) $Log)
'===== {0}   frames {1}   t {2:N1}...{3:N1} s' -f $Log, $d.n, ($d.t[0] / 1000.0), ($d.t[$d.n - 1] / 1000.0)
'  {0,9} {1,8} {2,9} {3,9} {4,7} {5,7} {6,-9} {7,7}' -f 't_s', 'base_m', 'dev%', 'ref_cnt', 'qf', 'fixQ', 'rej', 'att_q'
$seen = 0
for ($k = 0; $k -lt $d.n -and $seen -lt 160; $k++) {
    if ($d.baseline_m[$k] -le 0.01) { continue }
    $seen++
    $rf = $d.baseline_m[$k] / (1.0 + $d.baseline_dev_pct[$k] / 100.0)
    '  {0,9:N2} {1,8:N4} {2,9:N2} {3,9} {4,7} {5,7} {6,-9} {7,7}' -f ($d.t[$k] / 1000.0), $d.baseline_m[$k], $d.baseline_dev_pct[$k], $rf, $d.qf[$k], $d.fixQ[$k], $d.str.rej[$k], $d.att_q[$k]
}
