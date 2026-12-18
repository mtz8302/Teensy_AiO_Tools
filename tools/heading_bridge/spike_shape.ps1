param([string]$Log, [double]$MinV = 1.0, [double]$MinPeak = 1.5, [double]$StraightMax = 3.0,
      [int]$TopN = 12, [ValidateSet('az', 'att')][string]$Field = 'az', [switch]$AcceptedOnly)
# ============================================================================
# SHAPE of the peaks in the value that matters:
#   -Field az  -> az_out (column 49), what AgOpenGPS receives
#   -Field att -> the raw dual heading (column 6)
# and with -AcceptedOnly only frames the filter actually used (rej = none), so the
# incoming garbage (the 150 deg HPR flips) does not hide the real noise shape.
#   d[i]    = the step per 100 ms
#   shift   = median(after i+1..i+3) - median(before i-4..i-2):
#             ~0 = SPIKE (comes and goes), ~= the step = a real STEP/ramp
#   runLen  = consecutive frames above the threshold
# ============================================================================
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$LNS = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $LNS) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; att = [double]$g[6]; wheel = [double]$g[11]
            psi = [double]$g[12]; src = $g[15]; rej = $g[27]; az = [double]$g[49]
            wq = [double]$g[57]
            val = 0.0; d = 0.0; path = [double]::NaN; shift = 0.0; runLen = 1; ok = $false
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
function Med($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
function Pc($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
$DEG = 57.29577951308232
$dLat = 111320.0
foreach ($rw in $ROWS) { $rw.val = $(if ($Field -eq 'az') { $rw.az } else { $rw.att }) }
for ($i = 1; $i -lt $ROWS.Count; $i++) {
    $ROWS[$i].d = (W ($ROWS[$i].val - $ROWS[$i - 1].val))
    $ROWS[$i].ok = ($ROWS[$i].rej -eq 'none') -or (-not $AcceptedOnly)
}
for ($i = 5; $i + 5 -lt $ROWS.Count; $i++) {
    $mn = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
    $dxB = ($ROWS[$i].lon - $ROWS[$i - 5].lon) * $mn; $dyB = ($ROWS[$i].lat - $ROWS[$i - 5].lat) * $dLat
    $dxA = ($ROWS[$i + 5].lon - $ROWS[$i].lon) * $mn; $dyA = ($ROWS[$i + 5].lat - $ROWS[$i].lat) * $dLat
    if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -lt 0.25 -or [math]::Sqrt($dxA * $dxA + $dyA * $dyA) -lt 0.25) { continue }
    $dtW = $ROWS[$i + 5].t - $ROWS[$i - 5].t
    if ($dtW -gt 0.5) { $ROWS[$i].path = (W (([math]::Atan2($dxA, $dyA) - [math]::Atan2($dxB, $dyB)) * $DEG)) / $dtW }
}
for ($i = 5; $i + 4 -lt $ROWS.Count; $i++) {
    $after = New-Object System.Collections.Generic.List[double]
    $before = New-Object System.Collections.Generic.List[double]
    for ($k = $i + 1; $k -le $i + 3; $k++) { $after.Add($ROWS[$k].val) }
    for ($k = $i - 4; $k -le $i - 2; $k++) { $before.Add($ROWS[$k].val) }
    $ROWS[$i].shift = W ((Med $after) - (Med $before))
}
$run = 0
foreach ($rw in $ROWS) {
    if ($rw.v -ge $MinV -and $rw.ok -and -not [double]::IsNaN($rw.path) -and [math]::Abs($rw.path) -lt $StraightMax -and [math]::Abs($rw.d) -ge $MinPeak) { $run++ } else { $run = 0 }
    $rw.runLen = $run
}
$peaks = @($ROWS | Where-Object { $_.v -ge $MinV -and $_.ok -and -not [double]::IsNaN($_.path) -and [math]::Abs($_.path) -lt $StraightMax -and [math]::Abs($_.d) -ge $MinPeak })
Write-Host ("===== {0}   field={1}{2}   peaks |d| >= {3} deg/100ms, straight, v>={4}" -f `
    (Split-Path $Log -Leaf), $Field, $(if ($AcceptedOnly) { ' (accepted only)' } else { '' }), $MinPeak, $MinV)
$absd = @($peaks | ForEach-Object { [math]::Abs($_.d) })
Write-Host ("  peaks: {0}   |d| p50 {1} p90 {2} max {3}  (a 1.5 deg peak = 15 deg/s)" -f `
    $peaks.Count, ('{0:N2}' -f (Med $absd)), ('{0:N2}' -f (Pc $absd 0.9)), ('{0:N2}' -f (($absd | Measure-Object -Maximum).Maximum)))
$single = 0; $step = 0; $ramp = 0
foreach ($pk in $peaks) {
    if ([math]::Abs($pk.shift) -lt 0.5) { $single++ }
    elseif ([math]::Abs($pk.d) -gt 0) { if ([math]::Abs($pk.shift) -ge 0.6 * [math]::Abs($pk.d)) { $step++ } else { $ramp++ } }
}
Write-Host ("  SPIKE (came and went): {0,4}   RAMP (partial shift): {1,4}   STEP (the level moved): {2,4}" -f $single, $ramp, $step)
Write-Host ""
Write-Host ("{0,7} {1,5} {2,6} {3,8} {4,7} {5,7} {6,7} {7,7} {8,8} {9,7} {10,6} {11,5}" -f `
    't', 'v', 'wq', 'd0', 'd-2', 'd-1', 'd+1', 'd+2', 'shift', 'runLen', 'wheel', 'src')
foreach ($pk in ($peaks | Sort-Object -Property { [math]::Abs($_.d) } -Descending | Select-Object -First $TopN)) {
    $i = $ROWS.IndexOf($pk)
    if ($i -lt 2 -or ($i + 2) -ge $ROWS.Count) { continue }
    Write-Host ("{0,7:N1} {1,5:N2} {2,6:N0} {3,8:N2} {4,7:N2} {5,7:N2} {6,7:N2} {7,7:N2} {8,8:N2} {9,7} {10,6:N1} {11,5}" -f `
        $pk.t, $pk.v, $pk.wq, $pk.d, $ROWS[$i - 2].d, $ROWS[$i - 1].d, $ROWS[$i + 1].d, $ROWS[$i + 2].d, `
        $pk.shift, $pk.runLen, $pk.wheel, $pk.src)
}
Write-Host ""
Write-Host "--- run length (consecutive frames above the threshold) ----------------------"
$rl = @{}
foreach ($pk in $peaks) { $r = [int]$pk.runLen; if ($rl.ContainsKey($r)) { $rl[$r]++ } else { $rl[$r] = 1 } }
foreach ($k in ($rl.Keys | Sort-Object)) { Write-Host ("  run {0,2} frames: {1,4} peaks" -f $k, $rl[$k]) }
# ============================================================================
# SHAPE of the receiver's heading peaks: is a peak a SINGLE/DOUBLE-frame spike
# (comes and goes) or a RAMP / STEP (builds up and stays)? This decides which
# filter is right: a rate limiter handles spikes, a step needs to be followed.
#   d_att[i]   = the receiver's heading step per frame (deg per 100 ms)
#   neighbours = d_att of the 2 frames before and after
#   shift      = median(att[i+1..i+3]) - median(att[i-4..i-2]): ~0 = SPIKE,
#                ~= the step size = real STEP; and run length = consecutive frames
# The peaks are taken on STRAIGHT driving (|path turn rate| < StraightMax) so the
# movement is not a real turn.
# ============================================================================
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$LNS = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $LNS) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; att = [double]$g[6]; wheel = [double]$g[11]
            psi = [double]$g[12]; wq = [double]$g[57]
            dAtt = 0.0; path = [double]::NaN; shift = 0.0; runLen = 1
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
function Med($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
function F($x) { if ([double]::IsNaN($x)) { return '   n/a' }; return ('{0,7:N2}' -f $x) }
$RAD = 0.017453292519943295
$DEG = 57.29577951308232
$dLat = 111320.0
for ($i = 1; $i -lt $ROWS.Count; $i++) { $ROWS[$i].dAtt = (W ($ROWS[$i].att - $ROWS[$i - 1].att)) }
for ($i = 5; $i + 5 -lt $ROWS.Count; $i++) {
    $mn = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
    $dxB = ($ROWS[$i].lon - $ROWS[$i - 5].lon) * $mn; $dyB = ($ROWS[$i].lat - $ROWS[$i - 5].lat) * $dLat
    $dxA = ($ROWS[$i + 5].lon - $ROWS[$i].lon) * $mn; $dyA = ($ROWS[$i + 5].lat - $ROWS[$i].lat) * $dLat
    if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -lt 0.25 -or [math]::Sqrt($dxA * $dxA + $dyA * $dyA) -lt 0.25) { continue }
    $dtW = $ROWS[$i + 5].t - $ROWS[$i - 5].t
    if ($dtW -gt 0.5) { $ROWS[$i].path = (W (([math]::Atan2($dxA, $dyA) - [math]::Atan2($dxB, $dyB)) * $DEG)) / $dtW }
}
# shift around each peak: level AFTER (i+1..i+3) vs BEFORE (i-4..i-2)
for ($i = 5; $i + 4 -lt $ROWS.Count; $i++) {
    $after = New-Object System.Collections.Generic.List[double]
    $before = New-Object System.Collections.Generic.List[double]
    for ($k = $i + 1; $k -le $i + 3; $k++) { $after.Add($ROWS[$k].att) }
    for ($k = $i - 4; $k -le $i - 2; $k++) { $before.Add($ROWS[$k].att) }
    $ROWS[$i].shift = W ((Med $after) - (Med $before))
}
# run lengths of frames above the threshold
$run = 0
foreach ($rw in $ROWS) {
    if ($rw.v -ge $MinV -and -not [double]::IsNaN($rw.path) -and [math]::Abs($rw.path) -lt $StraightMax -and [math]::Abs($rw.dAtt) -ge $MinPeak) { $run++ } else { $run = 0 }
    $rw.runLen = $run
}
$peaks = @($ROWS | Where-Object { $_.v -ge $MinV -and -not [double]::IsNaN($_.path) -and [math]::Abs($_.path) -lt $StraightMax -and [math]::Abs($_.dAtt) -ge $MinPeak })
Write-Host ("===== {0}   peaks: |d_att| >= {1} deg/100ms while straight (|path|<{2} deg/s), v>={3}" -f (Split-Path $Log -Leaf), $MinPeak, $StraightMax, $MinV)
Write-Host ("  peaks found: {0} of {1} frames" -f $peaks.Count, $ROWS.Count)
$single = 0; $step = 0; $ramp = 0
foreach ($pk in $peaks) {
    if ([math]::Abs($pk.shift) -lt 0.5) { $single++ }
    elseif ([math]::Abs($pk.dAtt) -gt 0) {
        if ([math]::Abs($pk.shift) -ge 0.6 * [math]::Abs($pk.dAtt)) { $step++ } else { $ramp++ }
    }
}
Write-Host ("  SPIKE (comes and goes, level shift < 0.5 deg): {0}   RAMP (partial shift): {1}   STEP (shift ~= the step): {2}" -f $single, $ramp, $step)
Write-Host ""
Write-Host ("{0,7} {1,5} {2,6} {3,8} {4,7} {5,7} {6,7} {7,7} {8,7} {9,8} {10,6}" -f `
    't', 'v', 'wq', 'dAtt0', 'd-2', 'd-1', 'd+1', 'd+2', 'shift', 'runLen', 'wheel')
foreach ($pk in ($peaks | Sort-Object -Property { [math]::Abs($_.dAtt) } -Descending | Select-Object -First $TopN)) {
    $i = $ROWS.IndexOf($pk)
    if ($i -lt 2 -or ($i + 2) -ge $ROWS.Count) { continue }
    Write-Host ("{0,7:N1} {1,5:N2} {2,6:N0} {3,8:N2} {4,7:N2} {5,7:N2} {6,7:N2} {7,7:N2} {8,7:N2} {9,8} {10,6:N1}" -f `
        $pk.t, $pk.v, $pk.wq, $pk.dAtt, $ROWS[$i - 2].dAtt, $ROWS[$i - 1].dAtt, $ROWS[$i + 1].dAtt, $ROWS[$i + 2].dAtt, `
        $pk.shift, $pk.runLen, $pk.wheel)
}
Write-Host ""
Write-Host "--- how many CONSECUTIVE frames stay above the threshold (run length) --------"
$rl = @{}
foreach ($pk in $peaks) { $r = [int]$pk.runLen; if ($rl.ContainsKey($r)) { $rl[$r]++ } else { $rl[$r] = 1 } }
foreach ($k in ($rl.Keys | Sort-Object)) { Write-Host ("  run {0,2} frames: {1,4} peaks" -f $k, $rl[$k]) }