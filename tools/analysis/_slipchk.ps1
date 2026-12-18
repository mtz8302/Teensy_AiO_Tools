$ErrorActionPreference = 'Continue'
. "$PSScriptRoot\HrLog.ps1"
$f = @(Get-ChildItem -File -Filter '2026-10-03 16-04*.txt' | Sort-Object Name)[0]
$d = Read-HrLog $f.FullName
"file: $($f.Name)"
"names[36..40] : " + (($d.names[36..40]) -join ' | ')
"names[62..66] : " + (($d.names[62..66]) -join ' | ')
$p = @($d.PSObject.Properties.Name)
"props[62..66] : " + (($p[62..66]) -join ' | ')
"has travel    : " + ($p -contains 'travel')
"has az_out    : " + ($p -contains 'az_out')
"has rev       : " + ($p -contains 'rev')
"has dirchg    : " + ($p -contains 'dirchg')
"travel type   : " + $(if ($p -contains 'travel') { $d.travel.GetType().Name } else { 'MISSING' })
"az_out type   : " + $(if ($p -contains 'az_out') { $d.az_out.GetType().Name } else { 'MISSING' })
"rev[0..4]     : " + (($d.rev[0..4]) -join ' ')
"dirchg[0..4]  : " + (($d.dirchg[0..4]) -join ' ')
