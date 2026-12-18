param([string]$Filter = '2026-10-03*')
. "$PSScriptRoot\HrLog.ps1"
# Which literal strings does the HR 'rej' column carry in a given log? ('' vs 'none' vs reasons)
# Needed because the accepted marker changed between builds: the 03.10 logs write EMPTY,
# older logs write 'none'. Analysis only - no firmware involved.
foreach ($f in (Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    '===== {0}  ({1} frames)' -f $f.Name, $d.n
    $d.str.rej | Group-Object | Sort-Object Count -Descending | ForEach-Object {
        '   rej = [{0,-10}] {1,6}  ({2,5:N1} %)' -f $_.Name, $_.Count, (100.0 * $_.Count / [math]::Max(1, $d.n))
    }
    '   uni_hdgsd present: {0}' -f ($null -ne $d.uni_hdgsd)
}
