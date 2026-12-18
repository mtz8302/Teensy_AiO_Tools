param([string]$Filter = '2026-10-02 17-*')
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# How often does the POSITION COUNTER advance? The forward projection integrates ONLY on
# the ticks where no new fix arrived (HeadingBridge::updateProjection, "if (!newFix ...
# integrate)"). If the counter advances on nearly every 100 Hz tick, the projection is
# integrated almost never and the published position creeps - which is exactly what the
# 2026-10-02 17-38 log shows (published 0.03 m while the machine covers 0.30 m per 100 ms).
# The counter is the log column fix_cnt, incremented by GNSSProcessor on every new fix.
# ---------------------------------------------------------------------------------
"{0,-50} {1,6} {2,9} {3,10} {4,10} {5,9}" -f 'log','frames','duration','fix_cnt+/s','expected','integrate %'
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    if ($null -eq $d.fix_cnt) { "{0,-50}   (no fix_cnt column)" -f $f.Name; continue }
    $n = $d.n
    $inc = 0; for ($k = 1; $k -lt $n; $k++) { if ($d.fix_cnt[$k] -ne $d.fix_cnt[$k - 1]) { $inc++ } }
    $dur = ($d.t[$n - 1] - $d.t[0]) / 1000.0
    $perS = if ($dur -gt 0) { $inc / $dur } else { 0 }
    # the projection integrates on every tick (100 Hz) that carries no new fix
    $ticks = $dur * 100.0
    $intPct = if ($ticks -gt 0) { 100.0 * [math]::Max(0.0, ($ticks - $inc)) / $ticks } else { 0 }
    "{0,-50} {1,6} {2,8:N1}s {3,10:N1} {4,10:N1} {5,8:N1}%" -f $f.Name, $n, $dur, $perS, 10.0, $intPct
}
''
'fix_cnt+/s  = how many new position fixes per second the receiver delivered.'
'expected    = 10 (the receiver runs at 10 Hz).'
'integrate % = share of the 100 Hz ticks on which the projection actually integrated.'
'A value far below 100 % is the mechanism of a creeping (stalled) published position.'