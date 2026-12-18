$ErrorActionPreference = 'Continue'
. "$PSScriptRoot\HrLog.ps1"
$f = Get-ChildItem -Path "$PSScriptRoot\..\.." -File -Filter '2026-10-03 16-08*.txt' | Select-Object -First 1
$d = Read-HrLog $f.FullName
"n = $($d.n)"
"t_ms    : " + (($d.t_ms[0..5]) -join ' ')
"v_mps   : " + (($d.v_mps[0..5]) -join ' ')
"lat     : " + (($d.lat[0..3]) -join ' ')
"lon     : " + (($d.lon[0..3]) -join ' ')
"fix_cnt : " + (($d.fix_cnt[0..9]) -join ' ')
"pos_age : " + (($d.pos_age_ms[0..9]) -join ' ')
"gap_ms  : " + (($d.gap_ms[0..9]) -join ' ')
$u1 = ($d.fix_cnt | Select-Object -Unique)
"unique fix_cnt : $($u1.Count)   first: " + (($u1 | Select-Object -First 6) -join ' ')
$chgLat = 0; $chgAge = 0; $ageDrop = 0
for ($k = 1; $k -lt $d.n; $k++) {
    if ($d.lat[$k] -ne $d.lat[$k - 1] -or $d.lon[$k] -ne $d.lon[$k - 1]) { $chgLat++ }
    if ($d.fix_cnt[$k] -ne $d.fix_cnt[$k - 1]) { $chgAge++ }
    if ($d.pos_age_ms[$k] -lt $d.pos_age_ms[$k - 1]) { $ageDrop++ }
}
"frames where lat/lon changed : $chgLat"
"frames where fix_cnt changed : $chgAge"
"frames where pos_age DROPPED : $ageDrop"
