param([string]$Filter = '*6-24*', [double]$MinSpeed = 0.5, [int]$TopN = 12,
      [switch]$Direction, [double]$WinSec = 1.0, [double]$T0 = 0.0, [double]$T1 = 0.0)

# ============================================================================
# 2026-09-29: the operator reports "small jumps in AOG" under the trees and
# under the bridge, and "the direction of travel did not work at all" in the
# v-r log. This tool answers ONE question per event: did the POSITION move or
# the HEADING?
#
# The module publishes BOTH raw: the position goes to AOG unfiltered (lat/lon
# straight from the receiver, PAOGI), and the heading is the bridge output
# (psi - dualHeadingOffset). A jump in AOG is therefore either
#   * a POSITION jump (lat/lon step that the speed cannot explain), or
#   * a HEADING jump (az_out step the yaw rate cannot explain),
# and both are measured here independently of what the firmware believes about
# itself: the travel direction is recomputed from the POSITIONS.
#
# Columns are 0-based after the "HR," prefix:
#   0 HR, 1 t_ms, 2 lat, 3 lon, 4 v_mps, 5 cog, 6 att(dual), 7 roll, 8 qf,
#   9 sats, 10 fixQ, 11 wheel, 12 psi, 13 sigma, 14 bias, 15 src, 16 state,
#   17 f2f, 18 proj_ctk, 19 proj_rng, 20 proj_along, 21 proj_r, 22 mount,
#   23 sc, 24 slip, 25 baseline, 26 baseline_dev, 27 rej, 28 pf, 29 gap_ms,
#   30 vscale, 31 proj_upd, 32 fix_cnt, 33 pos_age_ms, 34..36 scale samples,
#   37 rev, 38 dirchg, 39 dirdev, 40 dirref_m, 41 dirsigma_m, 42 posfall,
#   43 posfall_m, 44 imu_rate, 45 imu_bias, 46 imu_hdg, 47 imu_hdg_off,
#   48 roll_bridge, 49 az_out, 50 aog_tgt, 51 pwm, 52 guid, 53 sc_b, 54 mdev,
#   55 mgate, 56 yr, 57 wq, 58 hdop
# ============================================================================
function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }
function Wrap360([double]$a) { while ($a -ge 360) { $a -= 360 }; while ($a -lt 0) { $a += 360 }; return $a }
function Stat($a, [string]$name, [string]$unit) {
    if (@($a).Count -eq 0) { Write-Host ('   {0,-14} n/a' -f $name); return }
    Write-Host ('   {0,-14} p50 {1,8:N3}  p90 {2,8:N3}  p99 {3,8:N3}  max {4,9:N3} {5}' -f `
        $name, (Pct $a 0.5), (Pct $a 0.9), (Pct $a 0.99), (Pct $a 0.999), $unit)
}

$f = (Get-ChildItem -Path . -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'log not found'; exit 1 }
$txt = [System.IO.File]::ReadAllText($f)
$L = $txt -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$r = New-Object System.Collections.Generic.List[object]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 59) { continue }
    # Columns 60...69 (0-based 59...68) exist since 2026-09-29 - old logs are still read.
    $psiatt = $null; $innov = $null; $gain = $null; $meas = -1; $travel = $null
    $rawstep = $null; $pubstep = $null; $publim = -1; $hdgres = -1; $dirveto = -1
    if ($g.Count -ge 69) {
        $psiatt = [double]$g[59]; $innov = [double]$g[60]; $gain = [double]$g[61]
        $meas = [int]$g[62]; $travel = [double]$g[63]; $rawstep = [double]$g[64]
        $pubstep = [double]$g[65]; $publim = [int]$g[66]; $hdgres = [int]$g[67]
        $dirveto = [int]$g[68]
    }
    # Columns 70...81 (0-based 69...80) exist since the single-antenna build (2026-09-29).
    $psiimu = $null; $imuflags = -1; $imuage = -1; $imuq = -1; $imuhdgraw = $null
    $imuroll = $null; $vwashsrc = -1; $rollsrc = -1; $cogok = -1; $travelwit = $null
    $nav = -1; $gpsflags = -1
    if ($g.Count -ge 81) {
        $psiimu = [double]$g[69]; $imuflags = [int]$g[70]; $imuage = [int]$g[71]
        $imuq = [int]$g[72]; $imuhdgraw = [double]$g[73]; $imuroll = [double]$g[74]
        $vwashsrc = [int]$g[75]; $rollsrc = [int]$g[76]; $cogok = [int]$g[77]
        $travelwit = [double]$g[78]; $nav = [int]$g[79]; $gpsflags = [int]$g[80]
    }
    # Columns 82/83 (0-based 81/82) exist since the P1 build (2026-09-30):
    # roll_susp = the frame was accepted although |roll| was outside the envelope
    # (heading confirmed by the VTG course, roll output held), yaw_zeroed = the
    # kinematic yaw rate was NOT used because the VWAS wheel quality is low.
    $rollsusp = -1; $yawzero = -1
    if ($g.Count -ge 83) {
        $rollsusp = [int]$g[81]; $yawzero = [int]$g[82]
    }
    # Columns 84...87 (0-based 83...86) exist since the P2 build (2026-09-30): the
    # rate limit that bounds how fast a measurement may pull psi.
    $rlAllowed = $null; $rlClip = -1; $rlPath = $null; $measR = $null
    if ($g.Count -ge 87) {
        $rlAllowed = [double]$g[83]; $rlClip = [int]$g[84]
        $rlPath = [double]$g[85]; $measR = [double]$g[86]
    }
    $r.Add([pscustomobject]@{
        t=[double]$g[1]; lat=[double]$g[2]; lon=[double]$g[3]; v=[double]$g[4]; cog=[double]$g[5]
        att=[double]$g[6]; qf=[int]$g[8]; sats=[int]$g[9]; fixQ=[int]$g[10]; wheel=[double]$g[11]
        psi=[double]$g[12]; sig=[double]$g[13]; src=$g[15]; state=$g[16]; rej=$g[27]; pf=[double]$g[28]
        gap=[double]$g[29]; fixcnt=[double]$g[32]; posage=[double]$g[33]
        rev=[int]$g[37]; dirchg=[int]$g[38]; dirdev=[double]$g[39]; dirref=[double]$g[40]; dirsig=[double]$g[41]
        posfall=[int]$g[42]; imurate=[double]$g[44]; imubias=[double]$g[45]; imuhdg=[double]$g[46]; imuhdgoff=[double]$g[47]
        rollbr=[double]$g[48]; az=[double]$g[49]
        tgt=[double]$g[50]; pwm=[int]$g[51]; guid=[int]$g[52]; scb=[double]$g[53]; mdev=[double]$g[54]
        mgate=[int]$g[55]; yr=[double]$g[56]; wq=[int]$g[57]; hdop=[double]$g[58]
        psiatt=$psiatt; innov=$innov; gain=$gain; meas=$meas; travel=$travel
        rawstep=$rawstep; pubstep=$pubstep; publim=$publim; hdgres=$hdgres; dirveto=$dirveto
        psiimu=$psiimu; imuflags=$imuflags; imuage=$imuage; imuq=$imuq; imuhdgraw=$imuhdgraw
        imuroll=$imuroll; vwashsrc=$vwashsrc; rollsrc=$rollsrc; cogok=$cogok
        travelwit=$travelwit; nav=$nav; gpsflags=$gpsflags
        rollsusp=$rollsusp; yawzero=$yawzero
        rlAllowed=$rlAllowed; rlClip=$rlClip; rlPath=$rlPath; measR=$measR })
}
$n = $r.Count
if ($n -lt 100) { 'too few HR frames'; exit 1 }
Write-Host ('==================== ' + (Split-Path $f -Leaf))
Write-Host ('   {0} HR frames over {1:N0} s   (avg {2:N1} Hz)' -f $n, (($r[-1].t - $r[0].t) / 1000.0), (1000.0 * $n / ($r[-1].t - $r[0].t)))
Write-Host ('   states: ' + (($r | Group-Object state | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join '  '))
Write-Host ('   headingQuality: ' + (($r | Group-Object qf | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join '  '))
Write-Host ('   fixQuality: ' + (($r | Group-Object fixQ | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join '  '))
Write-Host ('   reject (lastReject): ' + (($r | Group-Object rej | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join '  '))
Write-Host ('   source: ' + (($r | Group-Object src | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join '  '))
Stat ($r | ForEach-Object { $_.hdop })  'hdop'      ''
Stat ($r | ForEach-Object { $_.sig })   'sigma_deg' 'deg (published 1-sigma)'
Stat ($r | ForEach-Object { $_.gap })   'gap_ms'    'ms (path window)'
Stat ($r | ForEach-Object { $_.posage }) 'pos_age'  'ms'
Stat ($r | ForEach-Object { [math]::Abs($_.yr) }) 'model_yaw' 'deg/s (the model)'
Write-Host ('   posFaults counter: {0:N0} -> {1:N0}   posFallback frames {2}' -f $r[0].pf, $r[-1].pf, (@($r | Where-Object { $_.posfall -eq 1 }).Count))
Write-Host ''

# ---------------------------------------------------------------------------
# Per-frame steps: position (from lat/lon, recomputed independently) vs heading
# ---------------------------------------------------------------------------
$M_LAT = 111320.0
$cosLat = [math]::Cos($r[0].lat * [math]::PI / 180.0)
$M_LON = 111320.0 * $cosLat

$posJumps = New-Object System.Collections.Generic.List[object]
$hdgJumps = New-Object System.Collections.Generic.List[object]
$dsAll = New-Object System.Collections.Generic.List[double]
$dsRatio = New-Object System.Collections.Generic.List[double]
$dAzAll = New-Object System.Collections.Generic.List[double]
$gapFrames = 0
for ($i = 1; $i -lt $n; $i++) {
    $dt = ($r[$i].t - $r[$i-1].t) / 1000.0
    if ($dt -le 0.0 -or $dt -gt 2.0) { continue }
    $dN = ($r[$i].lat - $r[$i-1].lat) * $M_LAT
    $dE = ($r[$i].lon - $r[$i-1].lon) * $M_LON
    $ds = [math]::Sqrt($dN * $dN + $dE * $dE)
    $vAvg = 0.5 * ($r[$i].v + $r[$i-1].v)
    $dsExp = $vAvg * $dt
    $dAz = Wrap180 ($r[$i].az - $r[$i-1].az)
    $dPsi = Wrap180 ($r[$i].psi - $r[$i-1].psi)
    $dAtt = Wrap180 ($r[$i].att - $r[$i-1].att)
    $dCog = Wrap180 ($r[$i].cog - $r[$i-1].cog)
    $model = [math]::Abs(0.5 * ($r[$i].yr + $r[$i-1].yr)) * $dt      # allowed heading change
    if ($vAvg -ge $MinSpeed) {
        $dsAll.Add($ds)
        if ($dsExp -gt 0.02) { $dsRatio.Add($ds / $dsExp) }
        if ($dt -le 0.25) { $dAzAll.Add([math]::Abs($dAz)) } else { $gapFrames++ }
        # POSITION jump: the step is far beyond what the speed allows
        if ($ds -gt 0.8 -and $ds -gt ($dsExp + 0.5)) {
            $posJumps.Add([pscustomobject]@{ t=$r[$i].t; ds=$ds; dsExp=$dsExp; v=$vAvg; dAz=$dAz
                state=$r[$i].state; src=$r[$i].src; qf=$r[$i].qf; sats=$r[$i].sats; hdop=$r[$i].hdop
                fixQ=$r[$i].fixQ; posfall=$r[$i].posfall; gap=$r[$i].gap; posage=$r[$i].posage
                sig=$r[$i].sig; i=$i })
        }
        # HEADING jump: the step is far beyond what the yaw rate allows
        if ([math]::Abs($dAz) -gt 1.5 -and [math]::Abs($dAz) -gt ($model + 0.6) -and $dt -le 0.25) {
            $hdgJumps.Add([pscustomobject]@{ t=$r[$i].t; dAz=$dAz; dPsi=$dPsi; dAtt=$dAtt; dCog=$dCog
                model=$model; v=$vAvg; state=$r[$i].state; src=$r[$i].src; qf=$r[$i].qf; sats=$r[$i].sats
                hdop=$r[$i].hdop; sig=$r[$i].sig; wq=$r[$i].wq; wheel=$r[$i].wheel; i=$i })
        }
    }
}
Write-Host ('   position steps (v >= {0} m/s): |d_pos| p50 {1:N3} p90 {2:N3} p99 {3:N3} max {4:N3} m;  step/speed ratio p50 {5:N2} p90 {6:N2} p99 {7:N2}' -f `
    $MinSpeed, (Pct $dsAll 0.5), (Pct $dsAll 0.9), (Pct $dsAll 0.99), (Pct $dsAll 0.999), (Pct $dsRatio 0.5), (Pct $dsRatio 0.9), (Pct $dsRatio 0.99))
Write-Host ('   heading steps per 100 ms (dt <= 250 ms): |d_az_out| p50 {0:N2} p90 {1:N2} p99 {2:N2} max {3:N2} deg   (frames with dt > 250 ms: {4})' -f `
    (Pct $dAzAll 0.5), (Pct $dAzAll 0.9), (Pct $dAzAll 0.99), (Pct $dAzAll 0.999), $gapFrames)
Write-Host ('   >> POSITION jumps {0}   HEADING jumps {1}' -f $posJumps.Count, $hdgJumps.Count)
$pjBridged = @($posJumps | Where-Object { $_.posfall -eq 1 }).Count
$pjAog = $posJumps.Count - $pjBridged
Write-Host ('      position: {0} caught by the fall-back (posFallback=1, AOG sees the projection), {1} REACHED AOG' -f $pjBridged, $pjAog)
$hjAtt = @($hdgJumps | Where-Object { [math]::Abs($_.dAtt) -ge 1.0 }).Count
$hjFil = $hdgJumps.Count - $hjAtt
$hjCog = @($hdgJumps | Where-Object { $_.src -ne 'att' }).Count
Write-Host ('      heading : {0} came with the raw dual heading (d_att >= 1 deg, i.e. the measurement moved), {1} were FILTER-ONLY (att frozen)' -f $hjAtt, $hjFil)
Write-Host ('                {0} of them happened while the source was NOT att (cog/path/deadreck)' -f $hjCog)
Write-Host ''

if ($posJumps.Count -gt 0) {
    Write-Host '   -- POSITION jumps (the icon MOVES: lat/lon step beyond the speed) ----------------'
    Write-Host '        t_s    d_pos allowed      v  st      src     qf sats hdop fixQ  posfall   gapMs posAge  sigma'
    foreach ($e in ($posJumps | Sort-Object { -$_.ds } | Select-Object -First $TopN)) {
        Write-Host ('   {0,9:N1} {1,8:N3} {2,7:N3} {3,6:N2}  {4,-7} {5,-7} {6,3} {7,4} {8,4:N1} {9,4} {10,8} {11,6:N0} {12,6:N0} {13,6:N2}' -f `
            ($e.t / 1000.0), $e.ds, $e.dsExp, $e.v, $e.state, $e.src, $e.qf, $e.sats, $e.hdop, $e.fixQ, $e.posfall, $e.gap, $e.posage, $e.sig)
    }
    Write-Host ''
}
if ($hdgJumps.Count -gt 0) {
    Write-Host '   -- HEADING jumps (the icon ROTATES: az_out step beyond the yaw rate) ------------'
    Write-Host '        t_s    d_az   d_psi   d_att   d_cog allowed     v  st      src     qf sats hdop wq   sigma'
    foreach ($e in ($hdgJumps | Sort-Object { -[math]::Abs($_.dAz) } | Select-Object -First $TopN)) {
        Write-Host ('   {0,9:N1} {1,7:N2} {2,7:N2} {3,7:N2} {4,7:N2} {5,7:N2} {6,6:N2}  {7,-7} {8,-7} {9,3} {10,4} {11,4:N1} {12,3} {13,6:N2}' -f `
            ($e.t / 1000.0), $e.dAz, $e.dPsi, $e.dAtt, $e.dCog, $e.model, $e.v, $e.state, $e.src, $e.qf, $e.sats, $e.hdop, $e.wq, $e.sig)
    }
    Write-Host ''
}

# ---------------------------------------------------------------------------
# Truth check: the travel direction recomputed from the POSITIONS
# ---------------------------------------------------------------------------
# Over WinSec the net displacement gives a direction that no firmware state can
# fake. Everything else (psi, az_out, cog, att) is compared with it. A stretch
# where |az_out - travel| ~ 180 deg is a MIRRORED heading (wrong direction),
# not noise. The speed gates both the displacement and the comparison.
Write-Host ('   -- truth check over {0:N1} s windows (positions -> travel direction) -------------' -f $WinSec)
$devAz = New-Object System.Collections.Generic.List[double]
$devPsi = New-Object System.Collections.Generic.List[double]
$devCog = New-Object System.Collections.Generic.List[double]
$devAtt = New-Object System.Collections.Generic.List[double]
$mirror = 0; $winN = 0
$mirrorRuns = New-Object System.Collections.Generic.List[object]
$runStart = -1; $runEnd = -1; $runMax = 0.0
$j = 0
for ($i = 0; $i -lt $n; $i++) {
    while ($j -lt ($n - 1) -and ($r[$j].t - $r[$i].t) -lt ($WinSec * 1000.0)) { $j++ }
    $dtw = ($r[$j].t - $r[$i].t) / 1000.0
    if ($dtw -lt 0.6) { continue }
    $dN = ($r[$j].lat - $r[$i].lat) * $M_LAT
    $dE = ($r[$j].lon - $r[$i].lon) * $M_LON
    $net = [math]::Sqrt($dN * $dN + $dE * $dE)
    if ($net -lt 1.0) { continue }                       # not enough displacement
    $vAvg = 0.5 * ($r[$j].v + $r[$i].v)
    if ($vAvg -lt $MinSpeed) { continue }
    if ([math]::Abs($net - $vAvg * $dtw) -gt (0.5 * $vAvg * $dtw)) { continue }   # jumping fix
    $travel = Wrap360 ([math]::Atan2($dE, $dN) * 57.29577951308232)
    $a = [math]::Abs((Wrap180 ($r[$j].az - $travel)))
    # Only a STRAIGHT window can be judged: in a tight turn the chord direction of a
    # 1 s window is not the end heading, which alone produces 90...130 deg of
    # "deviation". A window counts as straight when the published heading did not
    # move more than 15 deg across it.
    $straight = [math]::Abs((Wrap180 ($r[$j].psi - $r[$i].psi))) -lt 15.0
    if (-not $straight) { continue }
    $winN++
    $devAz.Add($a)
    $devPsi.Add([math]::Abs((Wrap180 ($r[$j].psi - $travel))))
    $devCog.Add([math]::Abs((Wrap180 ($r[$j].cog - $travel))))
    $devAtt.Add([math]::Abs((Wrap180 ($r[$j].att - $travel))))
    if ($a -gt 120.0) {
        $mirror++
        if ($runStart -lt 0) { $runStart = $r[$i].t; $runMax = $a }
        $runEnd = $r[$j].t
        if ($a -gt $runMax) { $runMax = $a }
    } elseif ($runStart -ge 0) {
        $mirrorRuns.Add([pscustomobject]@{ t0=$runStart; t1=$runEnd; max=$runMax; dur=(($runEnd - $runStart) / 1000.0) })
        $runStart = -1
    }
}
if ($runStart -ge 0) { $mirrorRuns.Add([pscustomobject]@{ t0=$runStart; t1=$runEnd; max=$runMax; dur=(($runEnd - $runStart) / 1000.0) }) }
if ($winN -gt 0) {
    Write-Host ('   {0} windows with >= 1 m net displacement and a speed-consistent fix' -f $winN)
    Write-Host '   deviation from the TRUE travel direction (deg):'
    Write-Host ('     az_out (what AOG gets) : p50 {0,6:N2}  p90 {1,6:N2}  p99 {2,7:N2}' -f (Pct $devAz 0.5), (Pct $devAz 0.9), (Pct $devAz 0.99))
    Write-Host ('     psi    (bridge output) : p50 {0,6:N2}  p90 {1,6:N2}  p99 {2,7:N2}' -f (Pct $devPsi 0.5), (Pct $devPsi 0.9), (Pct $devPsi 0.99))
    Write-Host ('     cog    (VTG course)   : p50 {0,6:N2}  p90 {1,6:N2}  p99 {2,7:N2}' -f (Pct $devCog 0.5), (Pct $devCog 0.9), (Pct $devCog 0.99))
    Write-Host ('     att    (dual antenna): p50 {0,6:N2}  p90 {1,6:N2}  p99 {2,7:N2}' -f (Pct $devAtt 0.5), (Pct $devAtt 0.9), (Pct $devAtt 0.99))
    Write-Host ('   MIRRORED windows (|az_out - travel| > 120 deg): {0} of {1} ({2:N1} %)' -f $mirror, $winN, (100.0 * $mirror / $winN))
    if ($mirrorRuns.Count -gt 0) {
        Write-Host '        t_from    t_to   dur_s   max_dev'
        foreach ($m in ($mirrorRuns | Sort-Object { -$_.dur } | Select-Object -First $TopN)) {
            Write-Host ('   {0,9:N1} {1,8:N1} {2,7:N1} {3,9:N1}' -f ($m.t0 / 1000.0), ($m.t1 / 1000.0), $m.dur, $m.max)
        }
    }
} else { Write-Host '   no usable window (never >= 1 m net displacement at speed)' }
Write-Host ''

# ---------------------------------------------------------------------------
# Columns 60...69 (since 2026-09-29): did the corrections do their job?
# ---------------------------------------------------------------------------
if ($r[-1].psiatt -ne $null) {
    Write-Host '   -- NEW columns (60...69): what moved the heading, what AOG saw ---------------'
    # psi_att must stay CONSTANT: it is psi minus the attitude-derived body heading, i.e.
    # the pass-through check. A swing is what AgOpenGPS turns into "reverse".
    $pa = @($r | Where-Object { $_.psiatt -ne $null -and $_.qf -ge 3 -and $_.v -ge $MinSpeed } | ForEach-Object { $_.psiatt })
    if ($pa.Count -gt 0) {
        Write-Host ('   psi_att (must be constant): p10 {0,7:N1} p50 {1,7:N1} p90 {2,7:N1} deg   spread {3,6:N1}  (a big spread = the heading ran away from the antenna)' -f `
            (Pct $pa 0.1), (Pct $pa 0.5), (Pct $pa 0.9), ((Pct $pa 0.9) - (Pct $pa 0.1)))
    }
    # Which measurement fed the filter, and how hard did it pull?
    $measNames = @{ 0 = 'none'; 1 = 'att'; 2 = 'path'; 3 = 'cog'; 4 = 'imu'; 5 = 'proj' }
    $mix = $r | Where-Object { $_.meas -ge 0 } | Group-Object meas
    if ($mix) { Write-Host ('   filter source mix: ' + (($mix | Sort-Object Name | ForEach-Object { '{0}={1}' -f $measNames[[int]$_.Name], $_.Count }) -join '  ')) }
    $in = @($r | Where-Object { $_.innov -ne $null } | ForEach-Object { [math]::Abs($_.innov) })
    if ($in.Count -gt 0) { Write-Host ('   |innov| applied: p50 {0:N2} p90 {1:N2} p99 {2:N2} max {3:N2} deg   (gain p50 {4:N2}, max {5:N2})' -f `
        (Pct $in 0.5), (Pct $in 0.9), (Pct $in 0.99), (Pct $in 0.999),
        (Pct ($r | Where-Object { $_.gain -ne $null } | ForEach-Object { $_.gain }) 0.5),
        (Pct ($r | Where-Object { $_.gain -ne $null } | ForEach-Object { $_.gain }) 0.999)) }
    # Position: receiver step vs published step - the jump AOG sees.
    $raw = @($r | Where-Object { $_.rawstep -ne $null -and $_.rawstep -gt 0 } | ForEach-Object { $_.rawstep })
    $pub = @($r | Where-Object { $_.pubstep -ne $null -and $_.pubstep -gt 0 } | ForEach-Object { $_.pubstep })
    if ($raw.Count -gt 0) {
        Write-Host ('   raw_step (receiver) p50 {0:N2} p99 {1:N2} max {2:N2} m   |   pub_step (what AOG got) p50 {3:N2} p99 {4:N2} max {5:N2} m' -f `
            (Pct $raw 0.5), (Pct $raw 0.99), (Pct $raw 0.999), (Pct $pub 0.5), (Pct $pub 0.99), (Pct $pub 0.999))
        $pubJump = @($r | Where-Object { $_.pubstep -ne $null -and $_.pubstep -gt 1.0 -and $_.v -ge 0.5 }).Count
        Write-Host ('   published steps > 1 m while moving: {0}  <- 0 means no jump reached AgOpenGPS' -f $pubJump)
    }
    $lim = @($r | Where-Object { $_.publim -eq 1 }).Count
    Write-Host ('   publim (projection published): {0} frames ({1:N1} %)   hdg_res (heading re-seeds): {2}   dir_veto: {3}' -f `
        $lim, (100.0 * $lim / $n), ($r[-1].hdgres), ($r[-1].dirveto))
    for ($i = 1; $i -lt $n; $i++) {
        if ($r[$i].hdgres -ne $r[$i-1].hdgres) {
            Write-Host ('     heading RE-SEED #{0} at t {1:N1} s   psi_att was {2:N1} deg  (v {3:N2}, qf {4}, src {5})' -f `
                $r[$i].hdgres, ($r[$i].t / 1000.0), $r[$i].psiatt, $r[$i].v, $r[$i].qf, $r[$i].src)
        }
        if ($r[$i].dirveto -ne $r[$i-1].dirveto) {
            Write-Host ('     direction VETO  #{0} at t {1:N1} s   (v {2:N2}, dirDev {3:N1}, travel {4:N1}, rev {5})' -f `
                $r[$i].dirveto, ($r[$i].t / 1000.0), $r[$i].v, $r[$i].dirdev, $r[$i].travel, $r[$i].rev)
        }
    }
    Write-Host ''
}

# ---------------------------------------------------------------------------
# Columns 70...81 (single-antenna build, 2026-09-29): IMU, roll, sources, nav
# ---------------------------------------------------------------------------
if ($r[-1].nav -ge 0) {
    Write-Host '   -- NEW columns (70...81): IMU, roll, VWAS heading source, nav --------------'
    $navNames = @{ 0 = 'NONE'; 1 = 'PANDA'; 2 = 'PAOGI' }
    $srcNames = @{ 0 = 'bridge'; 1 = 'dual'; 2 = 'COG'; 255 = 'n/a' }
    $rollNames = @{ 0 = 'none'; 1 = 'dual'; 2 = 'IMU'; 3 = 'held' }
    $navMix = $r | Group-Object nav
    Write-Host ('   nav message: ' + (($navMix | Sort-Object Name | ForEach-Object { '{0}={1}' -f $navNames[[int]$_.Name], $_.Count }) -join '  ') +
        ('   | gps_flags (dual/INS/GPS/fix) last frame = {0}' -f $r[-1].gpsflags))
    $vs = $r | Group-Object vwashsrc
    Write-Host ('   VWAS heading source: ' + (($vs | Sort-Object Name | ForEach-Object { '{0}={1}' -f $srcNames[[int]$_.Name], $_.Count }) -join '  '))
    $rs = $r | Group-Object rollsrc
    Write-Host ('   roll source: ' + (($rs | Sort-Object Name | ForEach-Object { '{0}={1}' -f $rollNames[[int]$_.Name], $_.Count }) -join '  '))
    # IMU health: flags bit0 ok/fresh, bit1 heading used, bit2 rate used, bit3 rate unsupported
    $ok   = @($r | Where-Object { $_.imuflags -band 1 }).Count
    $hd   = @($r | Where-Object { $_.imuflags -band 2 }).Count
    $rt   = @($r | Where-Object { $_.imuflags -band 4 }).Count
    $uns  = @($r | Where-Object { $_.imuflags -band 8 }).Count
    Write-Host ('   IMU: ok/fresh {0} ({1:N1} %), heading used {2}, rate used {3}, RATE UNSUPPORTED (TM171) {4}' -f `
        $ok, (100.0 * $ok / $n), $hd, $rt, $uns)
    Stat ($r | Where-Object { $_.imuage -ge 0 } | ForEach-Object { $_.imuage }) 'imu_age_ms' 'ms'
    # psi_imu is the pass-through check for the IMU - like psi_att it must stay constant.
    $pi = @($r | Where-Object { $_.psiimu -ne $null -and ($_.imuflags -band 3) -eq 3 -and $_.v -ge $MinSpeed } | ForEach-Object { $_.psiimu })
    if ($pi.Count -gt 20) {
        Write-Host ('   psi_imu (must be constant): p10 {0,7:N1} p50 {1,7:N1} p90 {2,7:N1} deg   spread {3,6:N1}' -f `
            (Pct $pi 0.1), (Pct $pi 0.5), (Pct $pi 0.9), ((Pct $pi 0.9) - (Pct $pi 0.1)))
    } else { Write-Host ('   psi_imu: only {0} frames with a used IMU heading - not enough' -f $pi.Count) }
    # P1 (build 2026-09-30): the roll gate decoupled from the heading and the
    # kinematic rate switched off while the wheel quality is low.
    if ($r[-1].rollsusp -ge 0) {
        $rs = @($r | Where-Object { $_.rollsusp -eq 1 })
        $yz = @($r | Where-Object { $_.yawzero -eq 1 })
        Write-Host ('   P1: roll_susp (|roll| out of envelope, heading kept) {0} frames in {1} runs   yaw_zeroed (model rate off) {2} frames ({3:N1} %)' -f `
            $rs.Count, (@($rs | Group-Object { [int]($_.t / 10000) }).Count), $yz.Count, (100.0 * $yz.Count / $n))
        if ($rs.Count -gt 0) {
            Stat ($rs | ForEach-Object { [math]::Abs($_.rollbr) }) 'held roll' 'deg (roll published while |dualRoll| was large)'
        }
    }
    # P2 (build 2026-09-30): the physical rate limit and the COG damping.
    if ($r[-1].rlClip -ge 0) {
        $cl = @($r | Where-Object { $_.rlClip -eq 1 })
        $ra = @($r | Where-Object { $_.rlAllowed -ne $null } | ForEach-Object { $_.rlAllowed })
        $rp = @($r | Where-Object { $_.rlPath -ne $null } | ForEach-Object { $_.rlPath })
        $mr = @($r | Where-Object { $_.measR -ne $null } | ForEach-Object { $_.measR })
        Write-Host ('   P2: rate limit clipped {0} frames ({1:N1} %)   allowed rate p50 {2:N2} p90 {3:N2} deg/s   path bound active in {4} frames' -f `
            $cl.Count, (100.0 * $cl.Count / $n), (Pct $ra 0.5), (Pct $ra 0.9), (@($rp | Where-Object { $_ -gt 0.5 }).Count))
        Stat $mr 'meas_r' 'deg (R of the applied measurement - COG damping + adaptive)'
        # how much did the limiter take off? the heading step of clipped vs unclipped frames
        $sClipped = New-Object System.Collections.Generic.List[double]
        $sFree = New-Object System.Collections.Generic.List[double]
        for ($k = 1; $k -lt $n; $k++) {
            if ($r[$k].v -lt $MinSpeed) { continue }
            $d = [math]::Abs((Wrap180 ($r[$k].psi - $r[$k - 1].psi)))
            if ($r[$k].rlClip -eq 1) { $sClipped.Add($d) } else { $sFree.Add($d) }
        }
        if ($sClipped.Count -gt 5) {
            Write-Host ('      |d psi| per 100 ms: clipped frames p50 {0:N2} p90 {1:N2}   unclipped p90 {2:N2}' -f `
                (Pct $sClipped 0.5), (Pct $sClipped 0.9), (Pct $sFree 0.9))
        }
    }
    # The position travel witness: it is the truth for the direction decision.
    $tw = @($r | Where-Object { $_.travelwit -ne $null -and $_.travelwit -gt -100 } | ForEach-Object { $_.travelwit })
    Write-Host ('   travel_wit valid in {0} of {1} frames ({2:N1} %)   COG valid: ' -f `
        $tw.Count, $n, (100.0 * $tw.Count / $n) + (($r | Group-Object cogok | Sort-Object Name | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join ' '))
    # do the decisions agree with the witness? (rev is decided from psi, the witness from the positions)
    $agree = 0; $tested = 0
    foreach ($q in $r) {
        if ($q.travelwit -le -100 -or $q.v -lt $MinSpeed) { continue }
        $d = [math]::Abs((Wrap180 ($q.travelwit - $q.travel)))
        if ($d -gt 45.0) { continue }              # only comparable when they describe the same vector
        $tested++
        if ($q.rev -eq 1) { if ([math]::Abs((Wrap180 ($q.psi - $q.travelwit))) -gt 120.0) { $agree++ } }
        else              { if ([math]::Abs((Wrap180 ($q.psi - $q.travelwit))) -lt 60.0) { $agree++ } }
    }
    if ($tested -gt 20) {
        Write-Host ('   direction verdict vs position witness: {0} of {1} comparable frames agree ({2:N1} %)' -f `
            $agree, $tested, (100.0 * $agree / $tested))
    }
    Write-Host ''
}

# ---------------------------------------------------------------------------
# Direction of travel state (the v-r question)
# ---------------------------------------------------------------------------
if ($Direction) {
    Write-Host '   -- direction of travel state -------------------------------------------------------'
    $revFrames = @($r | Where-Object { $_.rev -eq 1 }).Count
    $chgFrames = @($r | Where-Object { $_.dirchg -eq 1 }).Count
    Write-Host ('   rev=1 in {0} of {1} frames ({2:N1} %)   dirChanging in {3} ({4:N1} %)' -f `
        $revFrames, $n, (100.0 * $revFrames / $n), $chgFrames, (100.0 * $chgFrames / $n))
    Stat ($r | ForEach-Object { $_.dirdev })  'dirDev'      'deg (published heading <-> travel)'
    Stat ($r | ForEach-Object { $_.dirref })  'dirRefDist'  'm (distance per evaluation)'
    Stat ($r | ForEach-Object { $_.dirsig })  'dirSigma'    'm'
    $moving = @($r | Where-Object { $_.v -ge $MinSpeed })
    $mWithEval = @($moving | Where-Object { $_.dirref -gt 0.2 })
    Write-Host ('   while moving (v >= {0}): {1} of {2} frames had an evaluation distance > 0.2 m ({3:N1} %)' -f `
        $MinSpeed, $mWithEval.Count, $moving.Count, (100.0 * $mWithEval.Count / [math]::Max(1, $moving.Count)))
    $mRev = @($moving | Where-Object { $_.rev -eq 1 })
    $mFwd = @($moving | Where-Object { $_.rev -eq 0 })
    Write-Host ('   moving frames with rev=1: {0}   with rev=0: {1}' -f $mRev.Count, $mFwd.Count)
    if ($mRev.Count -gt 0) { Write-Host ('     rev=1: dirDev p50 {0:N1} p90 {1:N1} deg | dirRef p50 {2:N2} m | v p50 {3:N2} m/s' -f `
        (Pct ($mRev | ForEach-Object { $_.dirdev }) 0.5), (Pct ($mRev | ForEach-Object { $_.dirdev }) 0.9), `
        (Pct ($mRev | ForEach-Object { $_.dirref }) 0.5), (Pct ($mRev | ForEach-Object { $_.v }) 0.5)) }
    if ($mFwd.Count -gt 0) { Write-Host ('     rev=0: dirDev p50 {0:N1} p90 {1:N1} deg | dirRef p50 {2:N2} m | v p50 {3:N2} m/s' -f `
        (Pct ($mFwd | ForEach-Object { $_.dirdev }) 0.5), (Pct ($mFwd | ForEach-Object { $_.dirdev }) 0.9), `
        (Pct ($mFwd | ForEach-Object { $_.dirref }) 0.5), (Pct ($mFwd | ForEach-Object { $_.v }) 0.5)) }
    Write-Host '   rev transitions:'
    for ($i = 1; $i -lt $n; $i++) {
        if ($r[$i].rev -ne $r[$i-1].rev) {
            Write-Host ('     t {0,9:N2} s   rev {1} -> {2}   v {3,5:N2} m/s   dirDev {4,6:N1} deg   state {5}  qf {6}  hdop {7:N1}  rej {8}' -f `
                ($r[$i].t / 1000.0), $r[$i-1].rev, $r[$i].rev, $r[$i].v, $r[$i].dirdev, $r[$i].state, $r[$i].qf, $r[$i].hdop, $r[$i].rej)
        }
    }
    Write-Host ''
}

# ---------------------------------------------------------------------------
# Is the published heading consistent with the RAW dual antenna (att)?
# ---------------------------------------------------------------------------
# att is the receiver's own antenna heading: body referenced, never mirrored by
# the firmware. So psi - att must stay CONSTANT while the machine drives (modulo
# the mount offset and side slip). If it flips by ~180 deg together with rev,
# the published heading was mirrored although the body did not turn around -
# that is the operator's "the direction of travel did not work".
Write-Host '   -- published heading vs the raw dual antenna (att), split by rev -------------'
foreach ($rq in @(0, 1)) {
    $sel = @($r | Where-Object { $_.rev -eq $rq -and $_.v -ge $MinSpeed -and $_.qf -ge 3 })
    if ($sel.Count -lt 20) { Write-Host ('     rev={0}: {1} frames with a trusted dual heading - not enough' -f $rq, $sel.Count); continue }
    $dAtt = $sel | ForEach-Object { (Wrap180 ($_.psi - $_.att)) }
    $dCog = $sel | ForEach-Object { (Wrap180 ($_.psi - $_.cog)) }
    Write-Host ('     rev={0}: {1} frames  |  psi-att p50 {2,7:N2} (p10 {3,7:N2} p90 {4,7:N2}) deg  |  psi-cog p50 {5,7:N2} deg  |  spread psi-att {6,6:N2}' -f `
        $rq, $sel.Count, (Pct $dAtt 0.5), (Pct $dAtt 0.1), (Pct $dAtt 0.9), (Pct $dCog 0.5), ((Pct $dAtt 0.9) - (Pct $dAtt 0.1)))
}
Write-Host ''

# ---------------------------------------------------------------------------
# WHERE is it jumpy? 10 s bins: heading steps with a quiet wheel, source mix
# ---------------------------------------------------------------------------
# The operator reports "areas" (unter Bäumen / unter der Brücke), so the events
# have to be localised in time. A "quiet wheel" (|d wheel| <= 0.5 deg per frame)
# removes the steering as a cause: what is left is reception.
Write-Host '   -- 10 s bins: heading steps > 1.0 deg with a quiet wheel ---------------------'
Write-Host '        t_from   frames  steps>1deg  steps>3deg  maxStep  src=att src=cog qf<3  posfall  st=LIVE'
$bin = 0
while ($bin -lt (($r[-1].t - $r[0].t) / 10000.0)) {
    $binStart = $r[0].t + $bin * 10000.0
    $blk = @($r | Where-Object { $_.t -ge $binStart -and $_.t -lt ($binStart + 10000.0) })
    if ($blk.Count -lt 10) { $bin++; continue }
    $s1 = 0; $s3 = 0; $mx = 0.0
    for ($k = 1; $k -lt $blk.Count; $k++) {
        if ([math]::Abs($blk[$k].wheel - $blk[$k-1].wheel) -gt 0.5) { continue }
        $d = [math]::Abs((Wrap180 ($blk[$k].az - $blk[$k-1].az)))
        if ($d -gt 1.0) { $s1++ }
        if ($d -gt 3.0) { $s3++ }
        if ($d -gt $mx) { $mx = $d }
    }
    Write-Host ('   {0,10:N0} {1,7} {2,10} {3,11} {4,8:N2} {5,7} {6,7} {7,5} {8,8} {9,8}' -f `
        ($binStart / 1000.0), $blk.Count, $s1, $s3, $mx, (@($blk | Where-Object { $_.src -eq 'att' }).Count),
        (@($blk | Where-Object { $_.src -eq 'cog' }).Count), (@($blk | Where-Object { $_.qf -lt 3 }).Count),
        (@($blk | Where-Object { $_.posfall -eq 1 }).Count), (@($blk | Where-Object { $_.state -eq 'LIVE' }).Count))
    $bin++
}
Write-Host ''

# ---------------------------------------------------------------------------
# Source switch: how big is the heading STEP when the source changes?
# ---------------------------------------------------------------------------
# The bridge holds one fused heading (psi) fed by att (dual antenna), cog (VTG)
# and the path. Every source has its own systematic offset and noise - so every
# switch between them pulls psi somewhere. If the switch itself produces the
# step, the operator sees the tractor "jump" although nothing drove wrong:
# reception did.
Write-Host '   -- heading step at a SOURCE switch (att <-> cog <-> path/deadreck) -------------'
$swSteps = New-Object System.Collections.Generic.List[double]
$swList = New-Object System.Collections.Generic.List[object]
$allSteps = New-Object System.Collections.Generic.List[double]
for ($i = 1; $i -lt $n; $i++) {
    $d = [math]::Abs((Wrap180 ($r[$i].az - $r[$i-1].az)))
    $allSteps.Add($d)
    if ($r[$i].src -eq $r[$i-1].src) { continue }
    if ([math]::Abs($r[$i].wheel - $r[$i-1].wheel) -gt 0.5) { continue }   # not a turn
    $swSteps.Add($d)
    $swList.Add([pscustomobject]@{ t=$r[$i].t; from=$r[$i-1].src; to=$r[$i].src; step=$d
        qf=$r[$i].qf; sats=$r[$i].sats; hdop=$r[$i].hdop; v=$r[$i].v
        dAtt=(Wrap180 ($r[$i].att - $r[$i-1].att)); state=$r[$i].state })
}
Write-Host ('   switches {0}   |d_az| at a switch: p50 {1:N2} p90 {2:N2} max {3:N2} deg   vs all frames p50 {4:N2} p99 {5:N2}' -f `
    $swSteps.Count, (Pct $swSteps 0.5), (Pct $swSteps 0.9), (Pct $swSteps 0.999), (Pct $allSteps 0.5), (Pct $allSteps 0.99))
if ($swList.Count -gt 0) {
    Write-Host '        t_s   from -> to        step   d_att     v  qf sats hdop  state'
    foreach ($e in ($swList | Sort-Object { -$_.step } | Select-Object -First $TopN)) {
        Write-Host ('   {0,9:N1}   {1,-8} -> {2,-8} {3,6:N2} {4,7:N2} {5,5:N2} {6,3} {7,4} {8,4:N1}  {9}' -f `
            ($e.t / 1000.0), $e.from, $e.to, $e.step, $e.dAtt, $e.v, $e.qf, $e.sats, $e.hdop, $e.state)
    }
}
Write-Host ''

# ---------------------------------------------------------------------------
# Trace window (per-frame dump) - for following a specific event by hand
# ---------------------------------------------------------------------------
if ($PSBoundParameters.ContainsKey('T0')) {
    Write-Host ('   -- trace t = {0:N1} ... {1:N1} s -------------------------------------------------' -f $T0, $T1)
    Write-Host '        t_s      v    psi    az    att    cog  wheel     yr  st     src     qf sats hdop  rev dirchg dirDev dirRef  rej      posfall sig   imuRate imuBias imuHdg hdgOff  sc_b  mdev mgate wq   hdop  psi_att meas travel raw_step pub_step publim  psi_imu imuFl vwas roll src2 travel_wit nav gpsFl'
    foreach ($q in $r) {
        $ts = $q.t / 1000.0
        if ($ts -lt $T0 -or $ts -gt $T1) { continue }
        Write-Host ('   {0,9:N2} {1,5:N2} {2,6:N1} {3,5:N1} {4,6:N1} {5,6:N1} {6,6:N2} {7,6:N1}  {8,-6} {9,-7} {10,3} {11,4} {12,4:N1} {13,4} {14,6} {15,7:N1} {16,6:N2}  {17,-8} {18,7} {19,6:N2} {20,7:N1} {21,7:N1} {22,6:N1} {23,7:N1} {24,6:N2} {25,6:N2} {26,5} {27,3} {28,6:N2} {29,7:N1} {30,4} {31,7:N1} {32,7:N2} {33,7:N2} {34,6}' -f `
            $ts, $q.v, $q.psi, $q.az, $q.att, $q.cog, $q.wheel, $q.yr, $q.state, $q.src, $q.qf, $q.sats, $q.hdop, `
            $q.rev, $q.dirchg, $q.dirdev, $q.dirref, $q.rej, $q.posfall, $q.sig, `
            $q.imurate, $q.imubias, $q.imuhdg, $q.imuhdgoff, $q.scb, $q.mdev, $q.mgate, $q.wq, $q.hdop, `
            $q.psiatt, $q.meas, $q.travel, $q.rawstep, $q.pubstep, $q.publim, `
            $q.psiimu, $q.imuflags, $q.vwashsrc, $q.rollsrc, $q.src, $q.travelwit, $q.nav, $q.gpsflags)
    }
    Write-Host ''
}
