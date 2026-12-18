param([string]$Filter = '2026-10-01*')
# Offline survey of the HR raw-frame logs (analysis only, nothing here touches the firmware).
# One line per log: columns, HR frames, duration, qf/fix mix, IMU presence, UNIHEADINGA presence.
function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in $files) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $L = $txt -split '<\\r><\\n>'
    $hr = New-Object System.Collections.Generic.List[string[]]
    $hdrCols = 0
    foreach ($l in $L) {
        if ($l.StartsWith('HR_HDR,')) { $hdrCols = ($l -split ',').Count; continue }
        if ($l.StartsWith('HR,')) { $g = $l.Split(','); $hr.Add($g) }
    }
    if ($hr.Count -eq 0) { "{0,-55} no HR frames" -f $f.Name; continue }
    $cols = ($hr | Group-Object { $_.Count } | Sort-Object Count -Descending | Select-Object -First 1).Name
    $t0 = [double]$hr[0][1]; $t1 = [double]$hr[$hr.Count-1][1]
    $qf4 = ($hr | Where-Object { $_.Count -ge 10 -and $_[8] -eq '4' }).Count
    $qf5 = ($hr | Where-Object { $_.Count -ge 10 -and $_[8] -eq '5' }).Count
    $qf0 = ($hr | Where-Object { $_.Count -ge 10 -and $_[8] -eq '0' }).Count
    $imu = 0; $uniNonZero = 0
    foreach ($g in $hr) {
        if ($g.Count -ge 76 -and $g[76] -ne '0' -and $g[76] -ne '') { $imu++ }
        if ($g.Count -ge 92 -and [double]$g[91] -ne 0) { $uniNonZero++ }
    }
    $vmax = ($hr | ForEach-Object { if ($_.Count -gt 4) { [double]$_[4] } else { 0 } } | Measure-Object -Maximum).Maximum
    "{0,-55} cols={1,3} hr={2,6} dur={3,6:N0}s vmax={4,5:N1} qf4={5,5} qf5={6,5} qf0={7,5} imuflags!=0={8,5} uniHdgSd!=0={9,5}" -f $f.Name, $cols, $hr.Count, (($t1-$t0)/1000.0), $vmax, $qf4, $qf5, $qf0, $imu, $uniNonZero
}
