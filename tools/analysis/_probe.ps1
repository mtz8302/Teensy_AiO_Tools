. "$PSScriptRoot\HrLog.ps1"
$root = Split-Path $PSScriptRoot -Parent | Split-Path -Parent
$f = (Get-ChildItem -Path $root -File -Filter '2026-10-03 12-52*').FullName
$sw = [Diagnostics.Stopwatch]::StartNew()
$d = Read-HrLog $f
'Read-HrLog: {0:N0} ms   frames {1}  cols {2}' -f $sw.ElapsedMilliseconds, $d.n, $d.names.Count
$sw.Restart()
$s = 0.0; for ($k = 1; $k -lt $d.n; $k++) { $s += $d.att_hdg_deg[$k] }
'indexed loop over {0} frames: {1:N0} ms' -f $d.n, $sw.ElapsedMilliseconds
$sw.Restart()
$x = New-Object System.Collections.Generic.List[double]
for ($k = 1; $k -lt $d.n; $k++) { $x.Add($d.att_hdg_deg[$k]) }
'List build {0}: {1:N0} ms' -f $x.Count, $sw.ElapsedMilliseconds
