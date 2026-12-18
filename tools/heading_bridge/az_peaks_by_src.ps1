param([string]$Filter = '2026-09-30*', [double]$MinV = 1.0, [double]$MinPeak = 1.5, [double]$StraightMax = 3.0)
# Counts the az_out peaks (what AOG receives) on STRAIGHT driving per log and
# splits them by the SOURCE that drove psi, plus the run-length distribution.
$files = Get-ChildItem -Path . -File -Filter $Filter | Sort-Object Name
foreach ($f in $files) {
    $t = [IO.File]::ReadAllText($f.FullName)
    $LNS = $t -split '<\r><\n>', 0, 'SimpleMatch'
    $R = New-Object System.Collections.Generic.List[object]
    foreach ($ln in $LNS) {
        $i = $ln.IndexOf('HR,')
        if ($i -lt 0) { continue }
        $g = $ln.Substring($i).Split(',')
        if ($g.Count -lt 81) { continue }
        $R.Add([pscustomobject]@{
                t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
                v = [double]$g[4]; src = $g[15]; az = [double]$g[49]; wq = [double]$g[57]
                d = 0.0; path = [double]::NaN; run = 1
            })
    }
    function M($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0.0 }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
    for ($i = 1; $i -lt $R.Count; $i++) { $d = $R[$i].az - $R[$i - 1].az; while ($d -gt 180) { $d -= 360 }; while ($d -lt -180) { $d += 360 }; $R[$i].d = $d }
    for ($i = 5; $i + 5 -lt $R.Count; $i++) {
        $mn = 111320.0 * [math]::Cos($R[$i].lat * [math]::PI / 180.0)
        $dxB = ($R[$i].lon - $R[$i - 5].lon) * $mn; $dyB = ($R[$i].lat - $R[$i - 5].lat) * 111320.0
        $dxA = ($R[$i + 5].lon - $R[$i].lon) * $mn; $dyA = ($R[$i + 5].lat - $R[$i].lat) * 111320.0
        if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -lt 0.25 -or [math]::Sqrt($dxA * $dxA + $dyA * $dyA) -lt 0.25) { continue }
        $dtW = $R[$i + 5].t - $R[$i - 5].t
        if ($dtW -gt 0.5) {
            $dd = ([math]::Atan2($dxA, $dyA) - [math]::Atan2($dxB, $dyB)) * 57.29577951308232
            while ($dd -gt 180) { $dd -= 360 }; while ($dd -lt -180) { $dd += 360 }
            $R[$i].path = $dd / $dtW
        }
    }
    $run = 0
    foreach ($rw in $R) {
        if ($rw.v -ge $MinV -and -not [double]::IsNaN($rw.path) -and [math]::Abs($rw.path) -lt $StraightMax -and [math]::Abs($rw.d) -ge $MinPeak) { $run++ } else { $run = 0 }
        $rw.run = $run
    }
    $pk = @($R | Where-Object { $_.v -ge $MinV -and -not [double]::IsNaN($_.path) -and [math]::Abs($_.path) -lt $StraightMax -and [math]::Abs($_.d) -ge $MinPeak })
    $straightN = @($R | Where-Object { $_.v -ge $MinV -and -not [double]::IsNaN($_.path) -and [math]::Abs($_.path) -lt $StraightMax }).Count
    $srcGroups = ($pk | Group-Object src | Sort-Object Count -Descending | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join ' '
    $v50 = M @($pk | ForEach-Object { $_.v })
    $d50 = M @($pk | ForEach-Object { [math]::Abs($_.d) })
    $run1 = @($pk | Where-Object { $_.run -eq 1 }).Count
    Write-Host ("{0,-52} straight {1,5}  peaks {2,3}  ({3,5:N1}/1000)  |d| p50 {4,4:N2}  v p50 {5,4:N1}  run1 {6,3}  src: {7}" -f `
        $f.Name, $straightN, $pk.Count, (1000.0 * $pk.Count / [math]::Max(1, $straightN)), $d50, $v50, $run1, $srcGroups)
}