param([string]$Log, [double]$Offset = 90.0, [double]$MinV = 1.0, [double]$Jit = 20.0)
# ============================================================================
# "Jitter" = a heading rotation the PATH does not show.
# The 2026-09-30 follow-up proved that |d psi| per 100 ms alone is NOT jitter: the
# burst at t=82.6...84.7 s in the tree log is a REAL ~100 deg turn (the position
# chord turns by -24...-48 deg/s, the COG by -66...-108 deg/s). So:
#   pathRate  = the turn rate of the POSITION chord (0.5 s before vs 0.5 s after)
#   headRate  = the turn rate of psi
#   jitter    = |headRate - pathRate|   (a rate, so the antenna lever-arm term
#               atan(omega*a/v) cancels - it is a constant DIRECTION offset)
# The direction offset (lever arm + side slip) is NOT counted, only the rate.
# ============================================================================
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$L = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; cog = [double]$g[5]; att = [double]$g[6]
            psi = [double]$g[12]; src = $g[15]; rej = $g[27]; wq = [double]$g[57]
            mdev = [double]$g[54]; mgate = [int]$g[55]; gain = 0.0; innov = 0.0
            azOut = [double]$g[49]
            headRate = [double]::NaN; pathRate = [double]::NaN; jit = [double]::NaN
        })
}
function Wrap180([double]$val) { while ($val -gt 180) { $val -= 360 }; while ($val -lt -180) { $val += 360 }; return $val }
function Med($arr) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor(0.5 * ($so.Count - 1))] }
function Pct($arr, [double]$pp) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor($pp * ($so.Count - 1))] }
function Fmt($xx) { if ([double]::IsNaN($xx)) { return '  n/a' }; return ('{0,7:N1}' -f $xx) }
$dLat = 111320.0
# path turn rate: direction of the chord BEFORE vs AFTER the frame
for ($i = 0; $i -lt $ROWS.Count; $i++) {
    if ($i -lt 5 -or ($i + 5) -ge $ROWS.Count) { continue }
    if ($ROWS[$i].v -lt $MinV) { continue }
    $mn = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
    # before: from i-5 to i ; after: from i to i+5
    $dxB = ($ROWS[$i].lon - $ROWS[$i - 5].lon) * $mn
    $dyB = ($ROWS[$i].lat - $ROWS[$i - 5].lat) * $dLat
    $dxA = ($ROWS[$i + 5].lon - $ROWS[$i].lon) * $mn
    $dyA = ($ROWS[$i + 5].lat - $ROWS[$i].lat) * $dLat
    if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -lt 0.25) { continue }
    if ([math]::Sqrt($dxA * $dxA + $dyA * $dyA) -lt 0.25) { continue }
    $dirB = [math]::Atan2($dxB, $dyB) * 180.0 / [math]::PI
    $dirA = [math]::Atan2($dxA, $dyA) * 180.0 / [math]::PI
    $dt = $ROWS[$i + 5].t - $ROWS[$i - 5].t
    if ($dt -lt 0.5) { continue }
    $ROWS[$i].pathRate = (Wrap180 ($dirA - $dirB)) / $dt
    if ($i -gt 0) {
        $dtH = $ROWS[$i].t - $ROWS[$i - 1].t
        if (($dtH -gt 0.02) -and ($dtH -lt 0.5)) {
            $ROWS[$i].headRate = (Wrap180 ($ROWS[$i].psi - $ROWS[$i - 1].psi)) / $dtH
            $ROWS[$i].jit = [math]::Abs($ROWS[$i].headRate - $ROWS[$i].pathRate)
        }
    }
}
Write-Host ("===== {0}   {1} frames   jitter threshold {2} deg/s" -f (Split-Path $Log -Leaf), $ROWS.Count, $Jit)
Write-Host ""
Write-Host "--- B  what AOG SEES: az_out (psi - offset + rate lead) vs psi ---------------"
$dj = New-Object System.Collections.Generic.List[double]
$dp = New-Object System.Collections.Generic.List[double]
$ld = New-Object System.Collections.Generic.List[double]
$gate = @{ 0 = New-Object System.Collections.Generic.List[double]; 1 = New-Object System.Collections.Generic.List[double] }
$prev = $null
foreach ($rw in $ROWS) {
    if ($rw.v -lt $MinV) { $prev = $rw; continue }
    if ($rw.azOut -ne 0.0 -and $rw.psi -ne 0.0) {
        $lead = [math]::Abs((Wrap180 (($rw.psi - $Offset) - $rw.azOut)))
        $ld.Add($lead)
        if ($null -ne $prev) {
            $dj.Add([math]::Abs((Wrap180 ($rw.azOut - $prev.azOut))))
            $dp.Add([math]::Abs((Wrap180 ($rw.psi - $prev.psi))))
            $gate[$rw.mgate].Add([math]::Abs((Wrap180 ($rw.azOut - $prev.azOut))))
        }
    }
    $prev = $rw
}
Write-Host ("  |d az_out| p50 {0} p90 {1} deg per 100 ms   |d psi| p50 {2} p90 {3}" -f `
    (Fmt (Med $dj)), (Fmt (Pct $dj 0.9)), (Fmt (Med $dp)), (Fmt (Pct $dp 0.9)))
Write-Host ("  |lead| = |(psi - offset) - az_out| (= smoothing + rate lead) p50 {0} p90 {1} max {2} deg" -f `
    (Fmt (Med $ld)), (Fmt (Pct $ld 0.9)), $(if ($ld.Count -gt 0) { '{0,7:N1}' -f ($ld | Measure-Object -Maximum).Maximum } else { 'n/a' }))
Write-Host ("  |d az_out| with model gate OFF: p50 {0} p90 {1}   with gate ON: p50 {2} p90 {3}" -f `
    (Fmt (Med $gate[0])), (Fmt (Pct $gate[0] 0.9)), (Fmt (Med $gate[1])), (Fmt (Pct $gate[1] 0.9)))
Write-Host ""
Write-Host "--- A  who rotates the heading without the PATH doing it? (v >= $MinV m/s) ---"
Write-Host ("{0,-34} {1,6} {2,9} {3,10} {4,9} {5,9} {6,9}" -f 'class', 'n', 'med|jit|', 'p90|jit|', 'jit>20/s', 'jit>40/s', 'head p90')
$classes = @(
    @{ name = 'att, wq>=30 (the gate case)'; ok = { param($x) $x.src -eq 'att' -and $x.wq -ge 30 } },
    @{ name = 'att, wq<30 (P1b case)     '; ok = { param($x) $x.src -eq 'att' -and $x.wq -lt 30 } },
    @{ name = 'cog/path, v<2 (4.3 case)  '; ok = { param($x) ($x.src -eq 'cog' -or $x.src -eq 'path') -and $x.v -lt 2.0 } },
    @{ name = 'cog/path, v>=2            '; ok = { param($x) ($x.src -eq 'cog' -or $x.src -eq 'path') -and $x.v -ge 2.0 } },
    @{ name = 'deadreck                 '; ok = { param($x) $x.src -eq 'deadreck' } }
)
foreach ($cl in $classes) {
    $sel = New-Object System.Collections.Generic.List[object]
    foreach ($rw in $ROWS) {
        if ([double]::IsNaN($rw.jit)) { continue }
        if (& $cl.ok $rw) { $sel.Add($rw) }
    }
    if ($sel.Count -eq 0) { Write-Host ("{0}   no frames" -f $cl.name); continue }
    $js = New-Object System.Collections.Generic.List[double]
    $hr = New-Object System.Collections.Generic.List[double]
    $n20 = 0; $n40 = 0
    foreach ($rw in $sel) {
        $js.Add($rw.jit); $hr.Add([math]::Abs($rw.headRate))
        if ($rw.jit -gt 20.0) { $n20++ }
        if ($rw.jit -gt 40.0) { $n40++ }
    }
    Write-Host ("{0} {1,6} {2,9} {3,10} {4,9} {5,9} {6,9}" -f `
        $cl.name, $sel.Count, (Fmt (Med $js)), (Fmt (Pct $js 0.9)), $n20, $n40, (Fmt (Pct $hr 0.9)))
}
