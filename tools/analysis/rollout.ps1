param([string]$Filter = '2026-10-01 20-*')
. "$PSScriptRoot\HrLog.ps1"
# Roll that leaves the module (roll_bridge_deg) by source (roll_src: 0 none, 1 dual, 2 IMU, 3 held/faded).
# AOG turns roll into a lateral position shift: sin(roll) * antennaHeight.  Antenna height assumed 2.5 m (parameter).
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in $files) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    $n = $d.n
    "== $($f.Name)"
    "   roll_src: " + (($d.roll_src | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join '  ')
    foreach ($src in 1,2,3) {
        $v = @(); for ($k=0;$k -lt $n;$k++) { if ($d.roll_src[$k] -eq $src) { $v += $d.roll_bridge_deg[$k] } }
        if ($v.Count -gt 10) { $s = Stat $v; "   src=$src n=$($s.n) roll_out p1 $([math]::Round((Pct $v 0.01),1)) p50 $([math]::Round($s.p50,1)) p99 $([math]::Round((Pct $v 0.99),1)) min/max $([math]::Round(($v|Measure-Object -Minimum).Minimum,1)) / $([math]::Round($s.max,1))" }
    }
    $big = 0; $shift = 0.0
    for ($k=0;$k -lt $n;$k++) { if ([math]::Abs($d.roll_bridge_deg[$k]) -gt 15) { $big++ } }
    "   frames with |roll_out| > 15 deg: $big / $n   -> lateral shift sin(roll)*2.5 m up to $([math]::Round(2.5*[math]::Sin(([math]::Abs(($d.roll_bridge_deg | ForEach-Object { [math]::Abs($_) } | Measure-Object -Maximum).Maximum))*[math]::PI/180),2)) m"
}
