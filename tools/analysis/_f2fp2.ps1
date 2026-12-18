$ErrorActionPreference = 'Continue'
. "$PSScriptRoot\HrLog.ps1"
$f = @(Get-ChildItem -File -Filter '2026-10-03 16-08*.txt' | Sort-Object Name)[0]
"file      : $($f.FullName)"
$d = Read-HrLog $f.FullName
"d type    : " + $d.GetType().FullName
"n prop    : " + ($d.n.GetType().FullName) + "  len=" + $d.n.Length
"t_ms type : " + ($d.t_ms.GetType().FullName) + "  len=" + $d.t_ms.Length
"lat type  : " + ($d.lat.GetType().FullName) + "  len=" + $d.lat.Length
"t_ms[0..3]: " + (($d.t_ms[0..3]) -join ' ')
"lat[0]    : " + $d.lat[0]
"names cnt : " + $d.names.Count
"names[1]  : " + $d.names[1] + "  names[32] : " + $d.names[32] + "  names[33] : " + $d.names[33]
"fix_cnt[0..3] : " + (($d.fix_cnt[0..3]) -join ' ')
