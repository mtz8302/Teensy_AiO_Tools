param([string]$Log, [double]$MinV = 0.3)
# Locates the events the operator describes: a stop (v ~ 0 for > 5 s) with a
# ~180 deg turn (the half circle) before/after it, and prints them with the
# heading, the wheel angle the VWAS reports, the model yaw and the guidance flag.
# Columns: 4 v, 5 cog, 11 wheel, 12 psi, 13 sigma, 15 src, 16 state, 37 rev,
#          49 az_out, 50 aog_tgt, 51 pwm, 52 guid, 56 yr, 57 wq, 71 imu_age
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$L = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; v = [double]$g[4]; cog = [double]$g[5]
            wheel = [double]$g[11]; psi = [double]$g[12]; sig = [double]$g[13]
            src = $g[15]; st = $g[16]; rev = [int]$g[37]; az = [double]$g[49]
            tgt = [double]$g[50]; pwm = [int]$g[51]; guid = [int]$g[52]
            yr = [double]$g[56]; wq = [double]$g[57]
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
Write-Host ("===== {0}   {1} frames, {2:N0} s, guid=1 in {3} frames" -f `
    (Split-Path $Log -Leaf), $ROWS.Count, $ROWS[$ROWS.Count - 1].t, @($ROWS | Where-Object { $_.guid -eq 1 }).Count)
Write-Host ""
Write-Host "--- stops (v < 0.15 m/s for >= 3 s) and half circles (|d Cog| > 120 deg) -----"
$stopStart = -1.0; $stopEnd = -1.0
$stops = New-Object System.Collections.Generic.List[object]
foreach ($rw in $ROWS) {
    if ($rw.v -lt 0.15) {
        if ($stopStart -lt 0.0) { $stopStart = $rw.t }
        $stopEnd = $rw.t
    } else {
        if ($stopStart -ge 0.0 -and ($stopEnd - $stopStart) -ge 3.0) {
            $stops.Add([pscustomobject]@{ from = $stopStart; to = $stopEnd; dur = ($stopEnd - $stopStart) })
        }
        $stopStart = -1.0
    }
}
foreach ($s in $stops) { Write-Host ("  STOP  t {0,7:N1} ... {1,7:N1} s   ({2:N1} s)" -f $s.from, $s.to, $s.dur) }
# half circle: compare the course in 15 s windows
for ($i = 0; $i + 150 -lt $ROWS.Count; $i += 50) {
    $a = $ROWS[$i]; $b = $ROWS[$i + 150]
    $d = [math]::Abs((W ($b.cog - $a.cog)))
    if ($d -gt 120.0) {
        $mid = ($a.t + $b.t) / 2.0
        # is it also in the heading and did it stay turned? (a U-turn, not a full circle)
        Write-Host ("  TURN  t {0,7:N1} ... {1,7:N1} s   dCog {2,6:N1} deg   psi {3,6:N1} -> {4,6:N1}   v {5:N2} -> {6:N2}   guid {7}/{8}" -f `
            $a.t, $b.t, $b.cog - $a.cog, $a.psi, $b.psi, $a.v, $b.v, $a.guid, $b.guid)
        $i += 100
    }
}
Write-Host ("{0,7} {1,7} {2,7} {3,7} {4,7} {5,6} {6,6} {7,5} {8,5} {9,5} | {10}" -f 't', 'v', 'cog', 'psi', 'wheel', 'wq', 'yr', 'guid', 'pwm', 'sig', 'src/state/rev')
$bin = -1; $acc = $null
foreach ($rw in $ROWS) {
    $b = [int][math]::Floor($rw.t / 5)
    if ($b -ne $bin) {
        if ($null -ne $acc) {
            Write-Host ("{0,7:N0} {1,7:N2} {2,7:N1} {3,7:N1} {4,7:N1} {5,6:N0} {6,6:N0} {7,5:N1} {8,5:N0} {9,5:N1} | {10}" -f `
                ($bin * 5), $acc.v, $acc.cog, $acc.psi, $acc.wheel, $acc.wq, $acc.yr, $acc.guid, $acc.pwm, $acc.sig, $acc.tag)
        }
        $bin = $b
        $acc = @{ n = 0; v = 0.0; cog = 0.0; psi = 0.0; wheel = 0.0; wq = 0.0; yr = 0.0; guid = 0.0; pwm = 0.0; sig = 0.0; tag = '' }
    }
    $acc.n++; $acc.v += $rw.v; $acc.cog += $rw.cog; $acc.psi += $rw.psi; $acc.wheel += $rw.wheel
    $acc.wq += $rw.wq; $acc.yr += $rw.yr; $acc.guid += $rw.guid; $acc.pwm += $rw.pwm; $acc.sig += $rw.sig
    $acc.tag = ('{0}/{1}/rev{2}' -f $rw.src, $rw.st, $rw.rev)
}
