param([string]$Filter = '*14-17*', [double]$MinSpeed = 0.8, [double]$StepThresh = 0.7,
      [int]$TopN = 8, [switch]$Startup, [double]$StartSec = 150)

# Check the 2026-09-27 afternoon logs against the operator reports:
#  1. "the tractor drove diagonally, the heading did not fit at the very beginning"
#     -> heading vs the direction of travel taken from the POSITIONS (independent of
#        every value the bridge computes itself), plus the wheel angle zero/bias and
#        the VWAS zero-trim lines of the same period (-Startup).
#  2. "under the trees the heading turned ~1 deg while the steering was calm"
#     -> per-frame heading steps with a quiet wheel: was the MEASUREMENT stepping
#        (att) or did only the filter move (psi/az_out)? Did the model predict it?
#  3. did the new gate do anything (mgate/mdev) and did the two-parameter estimator
#     settle (sc/sc_b)?
# Columns (0-based): 1 t, 2 lat, 3 lon, 4 v, 5 cog, 6 att, 8 qf, 9 sats, 10 fixQ,
#   11 wheel, 12 psi, 13 sigma, 14 bias, 15 src, 16 state, 22 mount, 23 sc, 27 rej,
#   39 dirdev, 49 az_out, 50 aog_tgt, 51 pwm, 52 guid, 53 sc_b, 54 mdev, 55 mgate
function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

$f = (Get-ChildItem -Path . -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'log not found'; exit 1 }
$txt = [System.IO.File]::ReadAllText($f)
$L = $txt -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$r = New-Object System.Collections.Generic.List[object]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 56) { continue }
    $r.Add([pscustomobject]@{
        t=[double]$g[1]; lat=[double]$g[2]; lon=[double]$g[3]; v=[double]$g[4]; cog=[double]$g[5]
        att=[double]$g[6]; qf=[int]$g[8]; sats=[int]$g[9]; fixQ=[int]$g[10]; wheel=[double]$g[11]
        psi=[double]$g[12]; sig=[double]$g[13]; bias=[double]$g[14]; src=$g[15]; state=$g[16]
        mount=[double]$g[22]; sc=[double]$g[23]; rej=$g[27]; dev=[double]$g[39]
        az=[double]$g[49]; tgt=[double]$g[50]; pwm=[int]$g[51]; guid=[int]$g[52]
        scb=[double]$g[53]; mdev=[double]$g[54]; mgate=[int]$g[55] })
}
$n = $r.Count
if ($n -lt 100) { 'too few HR frames'; exit 1 }
Write-Host ('== ' + (Split-Path $f -Leaf) + ('   {0} HR frames, {1} s' -f $n, ([math]::Round(($r[-1].t - $r[0].t) / 1000.0))))
$st = $r | Group-Object state | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }
Write-Host ('   states: ' + ($st -join '  '))
$q = $r | Group-Object qf | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }
Write-Host ('   headingQuality: ' + ($q -join '  '))
$gd = $r | Where-Object { $_.guid -eq 1 }
Write-Host ('   guidance engaged in {0} frames ({1:N0} %)' -f $gd.Count, (100.0 * $gd.Count / $n))
$mg = @($r | Where-Object { $_.mgate -eq 1 })
$mgQ = @($mg | Where-Object { $_.qf -eq 4 }).Count
$mgPct = 0.0; if ($mg.Count -gt 0) { $mgPct = 100.0 * $mgQ / $mg.Count }
Write-Host ('   model gate active in {0} frames ({1:N1} %); of those {2} had qf 4 ({3:N0} %) -> the rest is reception' -f `
    $mg.Count, (100.0 * $mg.Count / $n), $mgQ, $mgPct)
$md = $r | ForEach-Object { $_.mdev }
Write-Host ('   mdev: p50 {0:N2} p90 {1:N2} p99 {2:N2} deg   |  sc {3:N3}  sc_b {4:N2} deg  (last frame)' -f `
    (Pct $md 0.5), (Pct $md 0.9), (Pct $md 0.99), $r[-1].sc, $r[-1].scb)
Write-Host ''

if ($Startup) {
    # ---- 1. start-up: does the heading agree with the way the machine actually moved? --
    Write-Host ('   start-up ({0:N0} s): heading (az_out) against the POSITION bearing, mount, bias/sc_b' -f $StartSec)
    Write-Host '     t_s    v  fixQ   n   pos_bearing  az_out  hdg-bearing    mount   bias   sc_b   wheel  src    guid'
    $bin = 5.0; $t0 = $r[0].t
    while ($t0 -lt ($r[0].t + $StartSec * 1000)) {
        $t1 = $t0 + $bin * 1000
        $seg = @($r | Where-Object { $_.t -ge $t0 -and $_.t -lt $t1 })
        if ($seg.Count -ge 10) {
            $a = $seg[0]; $b = $seg[-1]
            $dn = ($b.lat - $a.lat) * 111320.0
            $de = ($b.lon - $a.lon) * 111320.0 * [math]::Cos($a.lat * [math]::PI / 180.0)
            $dist = [math]::Sqrt($dn * $dn + $de * $de)
            $brg = [math]::Atan2($de, $dn) * 180.0 / [math]::PI
            $head = $seg | ForEach-Object { $_.az }
            $fixq = Pct ($seg | ForEach-Object { $_.fixQ }) 0.5
            $mo = Pct ($seg | ForEach-Object { $_.mount }) 0.5
            $bi = Pct ($seg | ForEach-Object { $_.bias }) 0.5
            $sb = Pct ($seg | ForEach-Object { $_.scb }) 0.5
            $wh = Pct ($seg | ForEach-Object { $_.wheel }) 0.5
            $gu = @($seg | Where-Object { $_.guid -eq 1 }).Count
            $srcs = ($seg | Group-Object src | Sort-Object Count -Descending | Select-Object -First 1).Name
            $delta = '  (no move)'
            $brgTxt = ' too short'
            if ($dist -gt 1.0) {
                $brgTxt = ('{0,9:N1}' -f $brg)
                $delta = ('{0,12:N1}' -f (Wrap180 ((Pct $head 0.5) - $brg)))
            }
            Write-Host ('   {0,5:N1} {1,5:N2} {2,5} {3,4} {4} {5,8:N1} {6} {7,8:N1} {8,6:N2} {9,6:N2} {10,6:N1}  {11,-5} {12}' -f `
                (($t0 - $r[0].t) / 1000.0), (Pct ($seg | ForEach-Object { $_.v }) 0.5), $fixq, $seg.Count,
                $brgTxt, (Pct $head 0.5), $delta, $mo, $bi, $sb, $wh, $srcs, $gu)
        }
        $t0 = $t1
    }
    Write-Host '   VWAS zero lines (res / gain / trim / used / armed):'
    $zl = @($L | Where-Object { $_ -like '*VWAS zero:*' } | Select-Object -First 10)
    foreach ($z in $zl) {
        $m = [regex]::Match($z, 'VWAS zero: res=([^ ]+) gain=([^ ]+) trim=([^ ]+) used=([^ ]+).*?armed=(\d+)')
        if ($m.Success) {
            Write-Host ('     res={0,-7} gain={1,-7} trim={2,-8} used={3,-7} armed={4}' -f `
                $m.Groups[1].Value, $m.Groups[2].Value, $m.Groups[3].Value, $m.Groups[4].Value, $m.Groups[5].Value)
        }
    }
    Write-Host ''
}

# ---- 2. heading steps while the steering was calm --------------------------------
# The operator: "the heading turned about 1 degree although the steering was calm".
# A step is counted when az_out moves by >= StepThresh in one 100 ms frame while the
# wheel angle stayed still (<= 0.5 deg per frame, i.e. nobody was steering) and the
# machine was moving. The raw MEASUREMENT step (att) says whether the receiver
# produced it or the filter did, and the model rate says whether it was even possible.
Write-Host ('   heading steps >= {0:N1} deg per 100 ms with a quiet wheel (<= 0.5 deg/frame)' -f $StepThresh)
$events = New-Object System.Collections.Generic.List[object]
for ($i = 1; $i -lt $n; $i++) {
    if ($r[$i].v -lt $MinSpeed) { continue }
    if ($r[$i].state -ne 'LIVE' -or $r[$i - 1].state -ne 'LIVE') { continue }
    $dAz = Wrap180 ($r[$i].az - $r[$i - 1].az)
    if ([math]::Abs($dAz) -lt $StepThresh) { continue }
    if ([math]::Abs($r[$i].wheel - $r[$i - 1].wheel) -gt 0.5) { continue }
    $dAtt = Wrap180 ($r[$i].att - $r[$i - 1].att)
    $dPsi = Wrap180 ($r[$i].psi - $r[$i - 1].psi)
    $dtS = ($r[$i].t - $r[$i - 1].t) / 1000.0
    $allow = 57.29577951308232 * $r[$i].v * [math]::Tan($r[$i].wheel * [math]::PI / 180.0) / 2.14 * $dtS
    $events.Add([pscustomobject]@{ t=$r[$i].t; dAz=$dAz; dAtt=$dAtt; dPsi=$dPsi; allow=$allow
        wheel=$r[$i].wheel; dWheel=($r[$i].wheel - $r[$i - 1].wheel)
        dTgt=($r[$i].tgt - $r[$i - 1].tgt); dPwm=($r[$i].pwm - $r[$i - 1].pwm)
        v=$r[$i].v; qf=$r[$i].qf; src=$r[$i].src; guid=$r[$i].guid; mgate=$r[$i].mgate
        mdev=$r[$i].mdev; sig=$r[$i].sig; i=$i })
}
Write-Host ('   events: {0} of {1} frames' -f $events.Count, $n)
if ($events.Count -gt 0) {
    $byAtt = @($events | Where-Object { [math]::Abs($_.dAtt) -ge $StepThresh }).Count
    $dAzAz = $events | ForEach-Object { [math]::Abs($_.dAz) }
    $dAtAz = $events | ForEach-Object { [math]::Abs($_.dAtt) }
    $alAz = $events | ForEach-Object { [math]::Abs($_.allow) }
    Write-Host ('   |d az| p50 {0:N2} p90 {1:N2} | |d att| p50 {2:N2} p90 {3:N2} | model allowed p50 {4:N2} p90 {5:N2} deg' -f `
        (Pct $dAzAz 0.5), (Pct $dAzAz 0.9), (Pct $dAtAz 0.5), (Pct $dAtAz 0.9), (Pct $alAz 0.5), (Pct $alAz 0.9))
    Write-Host ('   the MEASUREMENT stepped too: {0} ({1:N0} %);  only the filter moved: {2} ({3:N0} %)' -f `
        $byAtt, (100.0 * $byAtt / $events.Count), ($events.Count - $byAtt), (100.0 * ($events.Count - $byAtt) / $events.Count))
    Write-Host '        t_s   d_az  d_att  d_psi  allowed  wheel  d_wheel  d_tgt  d_pwm    v   qf  src    guid mgate  mdev  sigma'
    foreach ($e in ($events | Sort-Object { -[math]::Abs($_.dAz) } | Select-Object -First $TopN)) {
        Write-Host ('   {0,8:N1} {1,6:N2} {2,6:N2} {3,6:N2} {4,8:N2} {5,6:N2} {6,8:N2} {7,6:N1} {8,6} {9,5:N2} {10,3}  {11,-5} {12,4} {13,5} {14,5:N2} {15,5:N2}' -f `
            ($e.t / 1000.0), $e.dAz, $e.dAtt, $e.dPsi, $e.allow, $e.wheel, $e.dWheel, $e.dTgt, $e.dPwm, $e.v, $e.qf, $e.src, $e.guid, $e.mgate, $e.mdev, $e.sig)
    }
    # does the step PERSIST (a real heading error) or come back (noise)?
    $persist = 0
    foreach ($e in $events) {
        $i = $e.i
        if (($i + 10) -lt $n) {
            $later = Wrap180 ($r[$i + 10].az - $r[$i - 1].az)
            if ([math]::Abs($later) -ge 0.6 * [math]::Abs($e.dAz) -and ($later * $e.dAz) -gt 0) { $persist++ }
        }
    }
    Write-Host ('   step still present 1 s later: {0} of {1} ({2:N0} %)  <- persistent = a real heading error, not a spike' -f `
        $persist, $events.Count, (100.0 * $persist / $events.Count))
}
