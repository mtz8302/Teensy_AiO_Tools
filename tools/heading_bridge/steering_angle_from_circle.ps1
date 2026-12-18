param([string]$Log = '.\log 2026-09-23 20-19.txt',
      [double]$WheelbaseM = 2.14,
      [double]$MinSpeed = 1.0,
      [double]$MinYawDegS = 2.0,
      [int]$Win = 10,
      [int]$TopN = 8,
      [double]$MaxWheelDeg = 45.0,
      [Alias('MinFixQ')][int]$MinHeadingQ = 4,
      [int]$MinSats = 0,
      [double]$MaxSigmaDeg = 0.0,
      [switch]$ForwardOnly)

# Maximum steering angle from the SMALLEST CIRCLE actually driven:
#     delta = atan(L / R)        (Ackermann, steady state)
# R from the heading rate: R = v / omega. The result is the EFFECTIVE angle at the
# wheel, so comparing it with the wheel angle the VWAS reported on that same circle
# gives the scale factor between them - and a counts-per-degree error is exactly such
# a scale error, so the script also prints what countsPerDegree would have to be.
# Unlike the AgOpenGPS wizard this needs no dedicated calibration circle.
# -ForwardOnly skips reversing: Ackermann still holds backwards, but reversing with a
# braked/locked wheel or turning on the spot is not a steady circle (it produced 0.8 m
# "circles" with a 3 deg wheel angle in the field logs).
#
# RECEPTION QUALITY FILTER (2026-09-27): the reference yaw rate comes from the dual
# heading, so a frame that the receiver produced under trees carries that error
# straight into the "measured" circle. Runs on 2026-09-27 gave implied wheelbases of
# 1.0 ... 4.8 m for the same 2.14 m machine until the quality filter was added - the
# outliers were bad-heading frames, not a wheel angle problem.
#
# The criterion is the HEADING quality (column 8: 0 no solution, 4 fixed, 5 float),
# i.e. -MinHeadingQ 4 requires the moving baseline to be RTK fixed. The satellite COUNT
# is NOT a quality measure (operator correction 2026-09-27): under trees it stays at
# 14...20 while the solution quality is what degrades - across the 2026-09-27 drives it
# covered 5...34 and did not separate anything. -MinSats therefore defaults to 0 (off)
# and exists only for a receiver whose count is known to be meaningful. -MaxSigmaDeg
# (column 13) is off by default as well and should stay off for this test: that sigma is
# the BRIDGE's own estimate, which the reception-quality factor inflates on purpose, so
# gating on it is circular (it discarded all 78 real turn frames of the 9-42 tree drive,
# which do carry headingQuality 4).
#
# L_implied = R * tan(wheel) is the wheelbase the frame implies. Plotting it against
# the wheel angle separates the two possible error shapes:
#   constant L_implied  => pure SCALE error in the wheel angle (or in cpd)
#   L_implied rising with the angle (small at small angles) => an OFFSET/bias
#   L_implied ~ wheelbase => the reported wheel angle and the geometry agree
# Columns: 1 t, 4 v, 8 qf, 9 sats, 11 wheel, 12 psi, 13 sigma, 15 src, 16 state, 37 rev

$t = [System.IO.File]::ReadAllText($Log)
$L = $t -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$ts = New-Object System.Collections.Generic.List[double]
$vs = New-Object System.Collections.Generic.List[double]
$ps = New-Object System.Collections.Generic.List[double]
$ws = New-Object System.Collections.Generic.List[double]
$ok = New-Object System.Collections.Generic.List[bool]
$rv = New-Object System.Collections.Generic.List[int]
$qf = New-Object System.Collections.Generic.List[int]
$st = New-Object System.Collections.Generic.List[int]
$sg = New-Object System.Collections.Generic.List[double]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 31) { continue }
    $ts.Add([double]$g[1]); $vs.Add([double]$g[4]); $ws.Add([double]$g[11])
    $ps.Add([double]$g[12]); $ok.Add(($g[16] -eq 'LIVE'))
    if ($g.Count -ge 40) { $rv.Add([int]$g[37]) } else { $rv.Add(-1) }   # -1 = not logged
    $qf.Add([int]$g[8]); $st.Add([int]$g[9]); $sg.Add([double]$g[13])
}
if ($ts.Count -lt 50) { 'not enough HR lines'; exit 1 }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }
function Med($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }

$cand = New-Object System.Collections.Generic.List[object]
$skippedRev = 0; $dropQf = 0; $dropSats = 0; $dropSig = 0; $dropWheelMove = 0
for ($i = $Win; $i -lt $ts.Count; $i++) {
    if (-not $ok[$i] -or -not $ok[$i - $Win]) { continue }
    if ($vs[$i] -lt $MinSpeed) { continue }
    if ($ForwardOnly -and $rv[$i] -eq 1) { $skippedRev++; continue }
    $dt = ($ts[$i] - $ts[$i - $Win]) / 1000.0
    if ($dt -lt 0.5 -or $dt -gt 2.0) { continue }
    # reception quality over the WHOLE window: the reference yaw rate is the dual
    # heading, so one bad frame in the window is enough to fake a wrong circle
    $bad = $false
    for ($j = ($i - $Win); $j -le $i; $j++) {
        if ($qf[$j] -lt $MinHeadingQ) { $bad = $true; break }
        if ($MinSats -gt 0 -and $st[$j] -lt $MinSats) { $bad = $true; break }
        if ($MaxSigmaDeg -gt 0 -and $sg[$j] -gt $MaxSigmaDeg) { $bad = $true; break }
    }
    if ($bad) {
        if ($qf[$i] -lt $MinHeadingQ) { $dropQf++ } elseif ($MinSats -gt 0 -and $st[$i] -lt $MinSats) { $dropSats++ } else { $dropSig++ }
        continue
    }
    # steady turn: the SIGNED yaw rate of the first and the second half must agree
    $h = [int]($Win / 2)
    $dtA = ($ts[$i - $h] - $ts[$i - $Win]) / 1000.0
    $dtB = ($ts[$i] - $ts[$i - $h]) / 1000.0
    if ($dtA -lt 0.2 -or $dtB -lt 0.2) { continue }
    $r1 = (Wrap180 ($ps[$i - $h] - $ps[$i - $Win])) / $dtA
    $r2 = (Wrap180 ($ps[$i] - $ps[$i - $h])) / $dtB
    if ([math]::Abs($r2) -lt $MinYawDegS) { continue }
    if ([math]::Abs($r2 - $r1) -gt (0.3 * [math]::Abs($r2))) { continue }
    $Rs = $vs[$i] / ($r2 * [math]::PI / 180.0)
    # physical floor: no wheel angle can exceed the configured maximum, so nothing
    # below L/tan(max) can be a real circle
    if ([math]::Abs($Rs) -lt ($WheelbaseM / [math]::Tan($MaxWheelDeg * [math]::PI / 180.0))) { continue }
    # wheel angle of the SAME steady stretch: only samples where the wheel is not being
    # moved (a steering reversal inside the window is not a steady circle either).
    # NOTE: the variable must NOT be called $wS - PowerShell is case-insensitive and
    # $wS would overwrite the wheel array $ws.
    $quietWheels = New-Object System.Collections.Generic.List[double]
    for ($j = [math]::Max(1, $i - $h); $j -le [math]::Min($ts.Count - 1, $i + $h); $j++) {
        if ([math]::Abs($ws[$j] - $ws[$j - 1]) -gt 0.5) { continue }
        $quietWheels.Add([double]$ws[$j])
    }
    if ($quietWheels.Count -lt 3) { $dropWheelMove++; continue }
    $steadyWheel = Med $quietWheels
    $cand.Add([pscustomobject]@{ R = [math]::Abs($Rs); t = $ts[$i]; v = $vs[$i]; yaw = $r2;
                                 rev = $rv[$i]; w = $steadyWheel; wc = $ws[$i]; ix = $i });
}
if ($cand.Count -eq 0) { 'no steady curved frames found - was the drive straight?'; exit 1 }

$sorted = @($cand | Sort-Object R)
$tight = $sorted[0]
$deltaGeo = [math]::Atan($WheelbaseM / $tight.R) * 180.0 / [math]::PI
$deltaRaw = [math]::Abs($tight.w)
$allW = @($ws | ForEach-Object { [math]::Abs($_) })

Write-Host ('== ' + (Split-Path $Log -Leaf) + '   L = {0:N2} m{1}' -f $WheelbaseM, $(if ($ForwardOnly) { ', forward only' } else { '' }))
Write-Host ('   steady curved frames used: {0} of {1} HR lines (reverse {2}, quality {3}/{4}/{5}, wheel moving {6})' -f `
    $cand.Count, $ts.Count, $skippedRev, $dropQf, $dropSats, $dropSig, $dropWheelMove)
Write-Host ('   quality gate: headingQuality >= {0}{1}{2}' -f $MinHeadingQ,
    $(if ($MinSats -gt 0) { (', sats >= {0}' -f $MinSats) } else { '' }),
    $(if ($MaxSigmaDeg -gt 0) { (', sigma <= {0:N1} deg' -f $MaxSigmaDeg) } else { '' }))
Write-Host '   tightest circles:'
foreach ($c in $sorted[0..([math]::Min($TopN - 1, $sorted.Count - 1))]) {
    Write-Host ('     R {0,6:N2} m   v {1,4:N2} m/s   yaw {2,5:N1} deg/s   wheel {3,6:N2} deg (center {4,6:N2})   -> delta_geo {5,5:N2} deg   {6}' -f `
        $c.R, $c.v, $c.yaw, $c.w, $c.wc, ([math]::Atan($WheelbaseM / $c.R) * 180.0 / [math]::PI),
        $(if ($c.rev -eq 1) { 'REVERSE' } elseif ($c.rev -eq 0) { 'forward' } else { '(rev not logged)' }))
}
Write-Host ('   tightest: R = {0:N2} m at t = {1:N1} s' -f $tight.R, ($tight.t / 1000.0))
Write-Host ('   -> geometric steering angle there : {0:N2} deg' -f $deltaGeo)
Write-Host ('   -> VWAS wheel angle, same stretch : {0:N2} deg' -f $deltaRaw)
if ($deltaRaw -gt 0.1) {
    Write-Host ('   -> scale VWAS -> geometry           : {0:N3}  (1.000 = VWAS scale correct)' -f ($deltaGeo / $deltaRaw))
    Write-Host ('      -> countsPerDegree should be {0:N1} % of the current value' -f (100.0 * $deltaRaw / $deltaGeo))
}
Write-Host ('   largest |wheel| in the whole log    : {0:N2} deg' -f ($allW | Measure-Object -Maximum).Maximum)

# ---------------------------------------------------------------------------
# The operator's relation over ALL steady stretches instead of one picked frame:
#     L_implied = R * tan(wheel)     (R = v / yaw_rate)
# A constant L_implied means the reported wheel angle is off by a pure factor;
# L_implied that GROWS with the wheel angle means an offset is present instead;
# L_implied ~ wheelbase means the model omega = v*tan(delta)/L is consistent and
# may be trusted - which is what a model-rate gate needs to know.
# Sign agreement matters too: wheel and yaw rate must have the SAME sign for the
# model to be coherent (a flipped wheel angle sensor would break every gate).
# ---------------------------------------------------------------------------
$same = 0; $tsum = 0
foreach ($c in $cand) { if (($c.w * $c.yaw) -gt 0) { $same++ } }
$li = $cand | ForEach-Object { $_.R * [math]::Tan([math]::Abs($_.w) * [math]::PI / 180.0) }
Write-Host ''
Write-Host ('   sign(wheel) == sign(yaw rate): {0} of {1} frames ({2:N0} %)' -f $same, $cand.Count, (100.0 * $same / $cand.Count))
Write-Host ('   L_implied over all steady frames: p10 {0:N2}  p25 {1:N2}  p50 {2:N2}  p75 {3:N2}  p90 {4:N2} m' -f `
    (Pct $li 0.10), (Pct $li 0.25), (Pct $li 0.50), (Pct $li 0.75), (Pct $li 0.90))
Write-Host '   L_implied per wheel angle bin (5 deg):'
$bins = @{}
foreach ($c in $cand) {
    if (($c.w * $c.yaw) -le 0) { continue }
    $bi = [int][math]::Truncate([math]::Abs($c.w) / 5.0) * 5
    if (-not $bins.ContainsKey($bi)) { $bins[$bi] = New-Object System.Collections.Generic.List[double] }
    $bins[$bi].Add($c.R * [math]::Tan([math]::Abs($c.w) * [math]::PI / 180.0))
}
foreach ($bi in ($bins.Keys | Sort-Object)) {
    $arr = $bins[$bi]
    if ($arr.Count -lt 3) { continue }
    Write-Host ('     {0,2:N0}..{1,2:N0} deg   n {2,4}   L_implied p50 {3,6:N2} m   p25 {4,6:N2}   p75 {5,6:N2}' -f `
        $bi, ($bi + 5), $arr.Count, (Pct $arr 0.5), (Pct $arr 0.25), (Pct $arr 0.75))
}
Write-Host '   (constant p50 across bins => scale error; rising with the angle => offset; ~wheelbase => model OK)'

# ---------------------------------------------------------------------------
# Robust 2-parameter fit of the operator's relation over the SAME candidates:
#     omega = v * tan(k * delta + b) / L
# with k the wheel angle SCALE (exactly what Config::steerScale means) and b the
# wheel angle OFFSET in degrees, both free. This is the operator's relation taken
# seriously: an angle error of the wheel sensor is a constant RATIO between wheel
# angle and heading change, so it must come out as k, while everything that is not
# proportional (sensor zero error, steering play/deadband) comes out as b - the two
# cannot masquerade as each other, and no scale has to be ASSUMED anywhere.
# Differences of two steady states (the differential form) give the same k; here the
# candidates already ARE steady states, so one fit uses all of them at once.
#
# Method: bounded grid search on the MEDIAN residual, not Gauss-Newton. A free k with
# a least-squares step walks into the tan pole (measured 2026-09-27: it returned
# k = 75.8 with a WORSE residual than k = 1), and the candidate set is bimodal - a
# subset of "steady" frames has a large wheel angle with an almost zero yaw rate
# (bad-heading stretches, see the quality mix below), which is exactly what drags a
# least-squares step away. The median ignores that half.
#
# DEGENERACY (why speed is not a second equation): v appears only as a factor here,
# so a speed error of +p % is indistinguishable from a scale error of -p %. With VTG
# as the only speed source (operator, 2026-09-27) the geometry can therefore fix
# the PRODUCT k/vScale, not k alone - which is why the bridge learns vScale from the
# along-track position residual and this fit only from the curvature ratio.
# ---------------------------------------------------------------------------
# NOTE UNITS: this returns DEGREES per second - the candidates' yaw rates are in
# deg/s. The first version returned rad/s and produced a median residual of 35 deg/s
# and a ratio of 47 (exactly the 57.3 factor), which drove the fit into the grid edge.
function ModelRate($v, $dDeg, $kk, $bb, $Lm) {
    return 57.29577951308232 * $v * [math]::Tan($kk * $dDeg * [math]::PI / 180.0 + $bb * [math]::PI / 180.0) / $Lm
}
# Plain double arrays + a NATIVE sort for the median: a pipeline Sort-Object per grid
# point took the script over 30 s per log on this machine.
function BuildFitArrays($list) {
    $n = $list.Count
    $va = New-Object 'double[]' $n; $wa = New-Object 'double[]' $n; $ya = New-Object 'double[]' $n
    for ($t = 0; $t -lt $n; $t++) {
        $c = $list[$t]; $va[$t] = [double]$c.v; $wa[$t] = [double]$c.w; $ya[$t] = [double]$c.yaw
    }
    return , @($va, $wa, $ya)
}
function MedianResid($va, $wa, $ya, $kk, $bb, $Lm) {
    $n = $va.Length
    $tmp = New-Object 'double[]' $n
    $rad0 = [math]::PI / 180.0
    $r57 = 57.29577951308232          # rad/s -> deg/s, see ModelRate
    for ($t = 0; $t -lt $n; $t++) {
        $tmp[$t] = [math]::Abs($r57 * $va[$t] * [math]::Tan(($kk * $wa[$t] + $bb) * $rad0) / $Lm - $ya[$t])
    }
    [Array]::Sort($tmp)
    return $tmp[[int]($n / 2)]
}
function FitScale($va, $wa, $ya, $Lm) {
    $bestK = 1.0; $bestB = 0.0; $bestP50 = [double]::MaxValue
    #           kLo,  kHi,  kStep, bLo, bHi, bStep
    $stage = @(@(0.60, 1.45, 0.05, -4.0, 4.0, 1.00),
               @(-0.05, 0.05, 0.01, -1.0, 1.0, 0.20),
               @(-0.01, 0.01, 0.002, -0.2, 0.2, 0.04))
    foreach ($st in $stage) {
        $k0 = if ($st[0] -lt 0) { $bestK + $st[0] } else { $st[0] }
        $k1 = if ($st[1] -lt 0) { $bestK + $st[1] } else { $st[1] }
        $b0 = if ($st[3] -lt 0) { $bestB + $st[3] } else { $st[3] }
        $b1 = if ($st[4] -lt 0) { $bestB + $st[4] } else { $st[4] }
        for ($k = $k0; $k -le $k1 + 1e-9; $k += [double]$st[2]) {
            for ($b = $b0; $b -le $b1 + 1e-9; $b += [double]$st[5]) {
                $p = MedianResid $va $wa $ya $k $b $Lm
                if ($p -lt $bestP50) { $bestP50 = $p; $bestK = $k; $bestB = $b }
            }
        }
    }
    return , @($bestK, $bestB, $bestP50)
}
# Candidates for the fit: the INFORMED range only. Below ~8 deg the wheel angle
# offset/play dominates (see the L_implied table: the 0..5 deg bin is pure noise), and
# a frame whose wheel angle and yaw rate have opposite signs is physically inconsistent
# (bad heading reference), so neither can shape a machine constant.
$fitC = @($cand | Where-Object { [math]::Abs($_.w) -ge 8.0 -and [math]::Abs($_.w) -le 45.0 -and
                                 (($_.w * $_.yaw) -gt 0) })
$arrA = BuildFitArrays $fitC
$fitA = FitScale $arrA[0] $arrA[1] $arrA[2] $WheelbaseM
$yawAbs = $fitC | ForEach-Object { [math]::Abs($_.yaw) }
Write-Host ''
Write-Host ('   fit omega = v*tan(k*delta + b)/L  over {0} of {1} steady frames (|wheel| 8..45 deg, sign consistent):' -f $fitC.Count, $cand.Count)
Write-Host ('      k = {0:N3}   b = {1:N2} deg   (L = {2:N2} m)' -f $fitA[0], $fitA[1], $WheelbaseM)
Write-Host ('      median |omega_model - omega_meas| in deg/s:  k=1,b=0 -> {0:N2}   fitted -> {1:N2}   (typical |yaw| p50 {2:N2})' -f `
    (MedianResid $arrA[0] $arrA[1] $arrA[2] 1.0 0.0 $WheelbaseM), $fitA[2], (Pct $yawAbs 0.5))
Write-Host ('      => steerScale would have to be {0:N3}; a v error of {1:N0} % would produce the same fit' -f `
    $fitA[0], (100.0 * (1.0 / $fitA[0] - 1.0)))
# The operator's ratio in its plainest form: by how much does the configured model
# (k = 1, b = 0) over- or under-predict the MEASURED heading rate in the informed
# range? 1.000 = model right; 0.860 = the model turns 16 % too hard, so the wheel
# angle scale has to be reduced by the same amount (the equivalent k is printed too,
# because tan is not linear).
$ratio = New-Object System.Collections.Generic.List[double]
foreach ($c in $fitC) {
    $mr = ModelRate $c.v $c.w 1.0 0.0 $WheelbaseM
    if ([math]::Abs($mr) -gt 0.5) { $ratio.Add($c.yaw / $mr) }
}
if ($ratio.Count -ge 10) {
    $rmed = Pct $ratio 0.5
    $dmed = Pct ($fitC | ForEach-Object { [math]::Abs($_.w) }) 0.5
    $keq = [math]::Atan($rmed * [math]::Tan($dmed * [math]::PI / 180.0)) * 180.0 / [math]::PI / $dmed
    Write-Host ('      median omega_meas/omega_model(k=1) = {0:N3}  -> equivalent k = {1:N3} at the median |wheel| {2:N1} deg (n {3})' -f `
        $rmed, $keq, $dmed, $ratio.Count)
}

# --- how good was the reception behind that evidence? ----------------------
# The reference yaw rate is the receiver's dual heading, so a wheel angle error can
# only be separated from a heading error where the heading is trustworthy. This mix
# decides whether the number above is evidence or rumour.
# The criterion is headingQuality (column 8). The satellite count is printed for
# information only - it is NOT a quality measure (operator 2026-09-27), and across the
# 2026-09-27 drives it covered 5...34 while staying at 14...20 under the trees.
$qBad = 0; $sigList = New-Object System.Collections.Generic.List[double]
$stMin = 999; $stMax = 0
foreach ($c in $fitC) {
    if ($qf[$c.ix] -lt 4) { $qBad++ }
    if ($st[$c.ix] -gt 0) {
        if ($st[$c.ix] -lt $stMin) { $stMin = $st[$c.ix] }
        if ($st[$c.ix] -gt $stMax) { $stMax = $st[$c.ix] }
    }
    $sigList.Add($sg[$c.ix])
}
$clean = @($fitC | Where-Object { $qf[$_.ix] -ge $MinHeadingQ })
Write-Host ''
Write-Host ('   evidence quality: headingQuality < 4 in {0} of {1} frames, sigma (bridge estimate) p50 {2:N2} p90 {3:N2} deg, sats seen {4}...{5}' -f `
    $qBad, $fitC.Count, (Pct $sigList 0.5), (Pct $sigList 0.9), $stMin, $stMax)
if ($clean.Count -ge 10 -and $clean.Count -lt $fitC.Count) {
    $arrB = BuildFitArrays $clean
    $fitB = FitScale $arrB[0] $arrB[1] $arrB[2] $WheelbaseM
    Write-Host ('   same fit on RTK-fixed heading frames only (headingQuality >= {0}): n {1}  ->  k = {2:N3}  b = {3:N2} deg  res p50 {4:N2} deg/s' -f `
        $MinHeadingQ, $clean.Count, $fitB[0], $fitB[1], $fitB[2])
} elseif ($clean.Count -ge 10) {
    Write-Host ('   every frame in the fit already has headingQuality >= {0} - the drive is clean' -f $MinHeadingQ)
} else {
    Write-Host ('   only {0} frames have headingQuality >= {1} - this drive cannot answer the question' -f $clean.Count, $MinHeadingQ)
}

