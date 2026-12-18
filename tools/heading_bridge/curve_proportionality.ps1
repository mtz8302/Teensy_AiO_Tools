param([string]$Log, [double]$L = 2.14, [double]$Offset = 90.0, [double]$MinV = 2.0, [double]$TurnMin = 6.0)
# ============================================================================
# WARNING (2026-09-30, later the same day): the k below uses frames with
# |path turn rate| >= TurnMin but WITHOUT requiring a STEADY turn. Transients
# (wheel just turned, yaw not built up yet, counter-steering) dominate and bias k
# LOW: it read p50 0.42 (implying a 2.4x scale error) while the steady-circle
# measurement (tools\heading_bridge\steering_angle_from_circle.ps1, the validated
# tool) gives 0.90...0.92 plus a ~1 deg offset. Use THIS script only for (B) the
# lever-arm sweep and (C) qualitative curve checks; for the wheel-angle SCALE/CPD
# always use steering_angle_from_circle.ps1.
#
# The operator's point remains: the wheel-angle <-> yaw-rate relation IS
# proportional (omega = v*tan(delta)/L), so the model does cover curves - the
# restriction to straight sections applies to my TRUTH checks only (lever arm).
#
# Robust subset: frames the filter itself TRUSTED (rej=none, src=att, wq >= 50,
# fixQ >= 4), so the gross errors of a cold start cannot dominate.
#   A  k = omega_path / (v*tan(wheel)/L)                        (1.00 = geometry fits)
#   B  robust lever arm a = median( (psi - chord) / (omega/v) )  (m)
#   C  model rate vs path rate on the same subset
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
            v = [double]$g[4]; att = [double]$g[6]; hdQ = [int]$g[8]; fixQ = [int]$g[10]
            wheel = [double]$g[11]; psi = [double]$g[12]; src = $g[15]; rej = $g[27]
            sc = [double]$g[23]; yr = [double]$g[56]; wq = [double]$g[57]
            pathRate = [double]::NaN; k = [double]::NaN; dev = [double]::NaN; x = [double]::NaN; ratio = [double]::NaN
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
function Med($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
function Pc($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Sd($a) { $n = @($a).Count; if ($n -lt 2) { return [double]::NaN }; $m = ($a | Measure-Object -Average).Average; $q = 0.0; foreach ($x in $a) { $q += ($x - $m) * ($x - $m) }; return [math]::Sqrt($q / ($n - 1)) }
function F($x) { if ([double]::IsNaN($x)) { return '  n/a' }; return ('{0,7:N2}' -f $x) }
$dLat = 111320.0
for ($i = 5; $i + 5 -lt $ROWS.Count; $i++) {
    $mn = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
    $dxB = ($ROWS[$i].lon - $ROWS[$i - 5].lon) * $mn; $dyB = ($ROWS[$i].lat - $ROWS[$i - 5].lat) * $dLat
    $dxA = ($ROWS[$i + 5].lon - $ROWS[$i].lon) * $mn; $dyA = ($ROWS[$i + 5].lat - $ROWS[$i].lat) * $dLat
    if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -lt 0.4 -or [math]::Sqrt($dxA * $dxA + $dyA * $dyA) -lt 0.4) { continue }
    $dirB = [math]::Atan2($dxB, $dyB) * 180.0 / [math]::PI
    $dirA = [math]::Atan2($dxA, $dyA) * 180.0 / [math]::PI
    $dtW = $ROWS[$i + 5].t - $ROWS[$i - 5].t
    if ($dtW -lt 0.5) { continue }
    $ROWS[$i].pathRate = (W ($dirA - $dirB)) / $dtW
    $m = [math]::Min(10, [math]::Min($i, $ROWS.Count - 1 - $i))
    $dx = ($ROWS[$i + $m].lon - $ROWS[$i - $m].lon) * $mn
    $dy = ($ROWS[$i + $m].lat - $ROWS[$i - $m].lat) * $dLat
    if ([math]::Sqrt($dx * $dx + $dy * $dy) -lt 1.0) { continue }
    $tr = [math]::Atan2($dx, $dy) * 180.0 / [math]::PI
    $ROWS[$i].dev = (W (($ROWS[$i].att + $Offset) - $tr))
    if ($ROWS[$i].v -gt 0.5) { $ROWS[$i].x = ($ROWS[$i].pathRate * 0.017453292519943295) / $ROWS[$i].v }
    if ($ROWS[$i].v -ge $MinV -and [math]::Abs($ROWS[$i].wheel) -gt 2.0) {
        $dRad = $ROWS[$i].wheel * 0.017453292519943295
        $exp = 57.29577951308232 * $ROWS[$i].v * [math]::Tan($dRad) / $L
        if ([math]::Abs($exp) -gt 1.0) { $ROWS[$i].k = $ROWS[$i].pathRate / $exp }
    }
}
$trust = @($ROWS | Where-Object {
        $_.v -ge $MinV -and $_.rej -eq 'none' -and $_.src -eq 'att' -and $_.wq -ge 50 -and
        $_.fixQ -ge 4 -and ($_.hdQ -eq 4 -or $_.hdQ -eq 5) -and -not [double]::IsNaN($_.pathRate)
    })
$cur = @($trust | Where-Object { [math]::Abs($_.pathRate) -ge $TurnMin })
Write-Host ("===== {0}   trusted subset: n={1}, of those in curves (|path|>={2} deg/s): {3}" -f `
    (Split-Path $Log -Leaf), $trust.Count, $TurnMin, $cur.Count)
Write-Host ""
Write-Host "--- A  proportionality in curves ------------------------------------------"
$kk = @($cur | Where-Object { -not [double]::IsNaN($_.k) } | ForEach-Object { $_.k })
if ($kk.Count -gt 10) {
    Write-Host ("  k = omega_path / (v*tan(wheel)/L):  p10 {0} p50 {1} p90 {2}   (1.00 = geometry fits)" -f `
        (F (Pc $kk 0.1)), (F (Med $kk)), (F (Pc $kk 0.9)))
    Write-Host ("  |wheel| p50 {0} deg   steer scale sc p50 {1}" -f `
        (F (Med ($cur | ForEach-Object { [math]::Abs($_.wheel) }))), (F (Med ($cur | ForEach-Object { $_.sc }))))
} else { Write-Host "  not enough curved frames" }
$rat = @($cur | Where-Object { [math]::Abs($_.yr) -gt 2.0 } | ForEach-Object { [math]::Abs($_.pathRate) / [math]::Abs($_.yr) })
Write-Host ("  |path| / |yr| (both signed rates):  p10 {0} p50 {1} p90 {2}   (<1 = model over-turns)" -f `
    (F (Pc $rat 0.1)), (F (Med $rat)), (F (Pc $rat 0.9)))
Write-Host ""
Write-Host "--- B  robust lever arm: a = median( (att - chord) / (omega/v) ) -----------"
$rc = @($cur | Where-Object { -not [double]::IsNaN($_.x) -and [math]::Abs($_.x) -gt 0.02 })
foreach ($rw in $rc) { $rw.ratio = $rw.dev / $rw.x }
$rr = @($rc | ForEach-Object { $_.ratio })
$aRob = Med $rr
Write-Host ("  n={0}   robust a = {1} m   ( |ratio| p10 {2} p90 {3} )" -f $rc.Count, (F $aRob), (F (Pc ($rr | ForEach-Object { [math]::Abs($_) }) 0.1)), (F (Pc ($rr | ForEach-Object { [math]::Abs($_) }) 0.9)))
$resid = New-Object System.Collections.Generic.List[double]
foreach ($rw in $rc) { $resid.Add($rw.dev - $aRob * $rw.x) }
Write-Host ("  (att - chord):        p50 {0}  sd {1} deg   n={2}" -f (F (Med ($rc | ForEach-Object { $_.dev }))), (F (Sd ($rc | ForEach-Object { $_.dev }))), $rc.Count)
Write-Host ("  after removing a*x:   p50 {0}  sd {1} deg   -> the rest IS the heading error/slip" -f (F (Med $resid)), (F (Sd $resid)))
Write-Host ""
Write-Host "--- C  lever-arm SWEEP: a that minimises (att - chord - atan(w*a/v)) --------"
Write-Host ("{0,8} {1,10} {2,10} {3,10} {4,7}" -f 'a_m', 'resid p50', 'resid sd', 'resid|p90', 'n')
foreach ($aTry in @(-4.0, -3.0, -2.5, -2.0, -1.5, -1.0, -0.5, 0.0, 0.5, 1.0, 1.5, 2.0)) {
    $res = New-Object System.Collections.Generic.List[double]
    foreach ($rw in $cur) {
        if ([double]::IsNaN($rw.pathRate) -or $rw.v -lt 0.5) { continue }
        $w = $rw.pathRate * 0.017453292519943295
        $beta = [math]::Atan($w * $aTry / $rw.v) * 57.29577951308232
        $res.Add($rw.dev - $beta)
    }
    if ($res.Count -gt 5) {
        Write-Host ("{0,8:N1} {1,10} {2,10} {3,10} {4,7}" -f `
            $aTry, (F (Med $res)), (F (Sd $res)), (F (Pc ($res | ForEach-Object { [math]::Abs($_) }) 0.9)), $res.Count)
    }
}
Write-Host "  (the minimum marks the effective arm: antenna distance from the rotation centre)"