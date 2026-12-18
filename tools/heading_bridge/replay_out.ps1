param(
    [string]$Filter = '2026-10-02 11-27*',
    [double]$OffsetDeg = [double]::NaN,
    [double]$SnapDeg = 3.0,
    [double]$SdGood = 1.0,
    [double]$BaseTolPct = 5.0,
    [double]$ResidRateFactor = 2.0,
    [double]$SmoothMs = 200.0,
    [double]$WheelbaseM = 2.14,
    [double]$WheelSlackDeg = 2.0,
    [double]$MarginDegS = 2.0,
    [double]$MinV = 2.0,
    [double]$StraightWheelDeg = 5.0,
    [double]$JumpThr = 1.5,
    [double]$TurnDegS = 3.0,
    [switch]$Sweep,
    [switch]$ExclImuRate
)
. "$PSScriptRoot\..\analysis\HrLog.ps1"

# ---------------------------------------------------------------------------------
# OFFLINE replay of the OUTPUT stage (the heading that goes to AgOpenGPS).
# Analysis only - nothing here is in the firmware.
#
# Why: the operator requirement is "no jumps in the AOG data, but still the current
# state without delay". The output stage decides that:
#     rawAz = psi - dualHeadingOffsetDeg                     (body heading, receiver frame)
#     sm   += a * wrap180(rawAz - sm)                         (LPF, tau = Config::outSmoothMs)
#     if |resid| > 3 deg -> sm = rawAz                        (the HARD SNAP, 2026-09-27)
#     az_out = sm + yawRateDegS * tau                         (rate lead)
# The hard snap let every receiver artifact above 3 deg reach AOG in ONE frame. Since
# 2026-10-02 ("Stufe 2") it is QUALITY-GATED: on a clean epoch it stays (no delay), on a
# degraded epoch the residual is rate-limited by the kinematics instead.
#
# Reported per variant:
#   JUMPS  |az step| > JumpThr per 100 ms frame while driving STRAIGHT (the symptom),
#   STEP95 p95 of that step (size of the worst common jump),
#   TURN   mean/p90 of az - (att+offset) on frames where the RECEIVER's own attitude says
#          the machine turns (|d att| > TurnDegS*dt) - the LAG indicator (should be ~0),
#   DEV    p50/p90/max of |az - (att+offset)| on RTK-fixed frames (overall fidelity).
#
# The 'logged' row is the firmware's own az_out; 'old fw' must reproduce it closely - that
# is the self-check that the replay is faithful.
#
# Examples:
#   powershell -NoProfile -File tools\heading_bridge\replay_out.ps1 -Filter '2026-10-02 11-27*'
#   powershell -NoProfile -File tools\heading_bridge\replay_out.ps1 -Filter '2026-10-01 13-25*' -Sweep
# ---------------------------------------------------------------------------------

$f = Get-ChildItem -File -Filter "$Filter.txt" | Select-Object -First 1
if ($null -eq $f) { Write-Host "no log matches '$Filter.txt'"; return }
$d = Read-HrLog $f.FullName
$n = $d.n
$hasUni = ($null -ne $d.uni_hdgsd)
$hasYr = ($null -ne $d.yr)
$hasMgate = ($null -ne $d.mgate)
$uniPresent = $hasUni -and ((@($d.uni_hdgsd | Where-Object { $_ -ne 0 }).Count) -gt 0)

# The offset the firmware subtracts before AOG. In healthy operation
# az_out = psi - dualHeadingOffsetDeg (the smoothing error is small compared to the
# offset), so the offset is the robust MEDIAN of (psi - az_out); a plain circular mean
# would be dragged by the runaway phases of a bad log.
if ([double]::IsNaN($OffsetDeg)) {
    $vals = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $n; $k++) {
        if ($d.qf[$k] -ne 4 -or $d.psi_deg[$k] -eq 0.0 -or $d.az_out[$k] -eq 0.0) { continue }
        $vals.Add((Wrap180 ($d.psi_deg[$k] - $d.az_out[$k])))
    }
    if ($vals.Count -gt 10) {
        $med = (Pct $vals 0.5)
        $ss = 0.0; $cc = 0.0; $m = 0
        foreach ($v in $vals) {
            if ([math]::Abs($v - $med) -le 12.0) {
                $r = $v * 0.017453292519943295
                $ss += [math]::Sin($r); $cc += [math]::Cos($r); $m++
            }
        }
        $OffsetDeg = if ($m -gt 10) { Wrap360 ([math]::Atan2($ss, $cc) * 57.29577951308232) } else { Wrap360 $med }
    } else { $OffsetDeg = 90.0 }
}

# Per-epoch quality - mirrors HeadingBridge::attitudeQualityNow().
$degraded = New-Object bool[] $n
for ($k = 0; $k -lt $n; $k++) {
    $deg = $false
    if ($d.qf[$k] -ne 4) { $deg = $true }
    if ($uniPresent) {
        if (($d.uni_hdgsd[$k] -le 0) -or ($d.uni_hdgsd[$k] -gt $SdGood)) { $deg = $true }
    }
    if (($null -ne $d.baseline_dev_pct) -and ($d.baseline_m[$k] -gt 0.01) -and
        ([math]::Abs($d.baseline_dev_pct[$k]) -gt $BaseTolPct)) { $deg = $true }
    $degraded[$k] = $deg
}

# Rebuild one output path. $gateQuality = $true runs the 2026-10-02 quality gate;
# $false reproduces the firmware before the change (hard snap whenever |resid| > SnapDeg).
function SimOut([bool]$gateQuality, [double]$sdGood, [int]$confirmFrames = 1, [int]$holdMaxMs = 300) {
    $az = New-Object double[] $n
    $init = $false; $sm = 0.0
    $tau = $SmoothMs / 1000.0
    $pendSign = 0; $pendMag = 0.0; $pendCount = 0; $holdSince = 0.0
    for ($k = 0; $k -lt $n; $k++) {
        $raw = Wrap360 ($d.psi_deg[$k] - $OffsetDeg)
        if (-not $init) { $sm = $raw; $init = $true }
        $dt = if ($k -gt 0) { ($d.t[$k] - $d.t[$k - 1]) / 1000.0 } else { 0.1 }
        if ($dt -le 0.001 -or $dt -gt 1.0) { $dt = 0.1 }
        $a = if ($tau -gt 0) { 1.0 - [math]::Exp(-$dt / $tau) } else { 1.0 }
        $resid = Wrap180 ($raw - $sm)
        $step = $a * $resid
        $deg = $degraded[$k]
        if ($gateQuality -and $uniPresent) {
            $deg = ($d.qf[$k] -ne 4)
            if (($d.uni_hdgsd[$k] -le 0) -or ($d.uni_hdgsd[$k] -gt $sdGood)) { $deg = $true }
            if (($null -ne $d.baseline_dev_pct) -and ($d.baseline_m[$k] -gt 0.01) -and
                ([math]::Abs($d.baseline_dev_pct[$k]) -gt $BaseTolPct)) { $deg = $true }
        }
        if ($gateQuality -and $deg) {
            # mirrors the firmware: on a degraded epoch a big residual is HELD until a
            # second frame confirms it, small residuals are physically rate-bounded
            $mag = [math]::Abs($resid)
            $sgn = if ($resid -ge 0) { 1 } else { -1 }
            $big = ($mag -gt $SnapDeg)
            $confirmed = $false
            if ($big) {
                if (($pendSign -eq $sgn) -and ($mag -ge (0.5 * $pendMag))) { $pendCount++ }
                else { $pendCount = 1; $holdSince = $d.t[$k] }
                $pendSign = $sgn; $pendMag = $mag
                $confirmed = ($pendCount -gt $confirmFrames) -or (($d.t[$k] - $holdSince) -ge $holdMaxMs)
            } else {
                $pendCount = 0; $pendSign = 0; $pendMag = 0.0
            }
            if ($confirmed) {
                $step = $resid
            } else {
                if ($big) { $step = 0.0 }
                $v = $d.v_mps[$k]
                $wh = [math]::Abs($d.wheel_deg[$k]) + $WheelSlackDeg
                $rb = (57.29577951308232 * $v * [math]::Tan($wh * 0.017453292519943295) /
                       $WheelbaseM + $MarginDegS) * $ResidRateFactor
                $ms = $rb * $dt
                if (($ms -gt 0.0) -and ([math]::Abs($step) -gt $ms)) { $step = [math]::Sign($step) * $ms }
            }
        } else {
            if ([math]::Abs($resid) -gt $SnapDeg) { $step = $resid }
        }
        $sm = Wrap360 ($sm + $step)
        $yr = 0.0
        if ($hasYr) { $yr = $d.yr[$k] }
        if ($hasMgate -and ($d.mgate[$k] -eq 1)) { $yr = 0.0 }
        $az[$k] = Wrap360 ($sm + $yr * $tau)
    }
    return ,$az
}

function Metrics([double[]]$az, [string]$label) {
    $jumps = 0; $steps = @(); $terr = @(); $devs = @(); $maxdev = 0.0; $skip = 0
    $j5 = 0; $j10 = 0; $nAll = 0
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        # broad definition (same as azsteps.ps1): any moving frame, az_out step > 5 / > 10 deg
        if ($d.v_mps[$k] -gt 0.3) {
            $nAll++
            $sa = [math]::Abs((Wrap180 ($az[$k] - $az[$k - 1])))
            if ($sa -gt 5.0) { $j5++ }
            if ($sa -gt 10.0) { $j10++ }
        }
        if ($ExclImuRate -and ($null -ne $d.imu_flags)) {
            # imu_flags bit2 = "the IMU rate drives the model" - in these frames the LEAD
            # term is the IMU's, not the model's, so they cannot judge the output gate.
            if (([int]$d.imu_flags[$k] -band 4) -ne 0) { $skip++; continue }
        }
        $truth = $d.att_hdg_deg[$k]
        $truthPrev = $d.att_hdg_deg[$k - 1]
        $dTr = [math]::Abs((Wrap180 ($truth - $truthPrev)))
        if (($d.v_mps[$k] -gt $MinV) -and ([math]::Abs($d.wheel_deg[$k]) -lt $StraightWheelDeg)) {
            $s = [math]::Abs((Wrap180 ($az[$k] - $az[$k - 1])))
            $steps += $s
            if ($s -gt $JumpThr) { $jumps++ }
        }
        if (($d.qf[$k] -eq 4) -and ($dTr -gt ($TurnDegS * $dt))) {
            $terr += (Wrap180 ($az[$k] - $truth))
        }
        if ($d.qf[$k] -eq 4) {
            $dv = [math]::Abs((Wrap180 ($az[$k] - $truth)))
            $devs += $dv
            if ($dv -gt $maxdev) { $maxdev = $dv }
        }
    }
    $terrAbs = @($terr | ForEach-Object { [math]::Abs($_) })
    [pscustomobject]@{
        nSkippedImu = $skip
        j5 = $j5
        j10 = $j10
        nAll = $nAll
        label = $label
        jumps = $jumps
        nStraight = $steps.Count
        stepP50 = (Pct $steps 0.5)
        stepP95 = (Pct $steps 0.9)
        nTurn = $terr.Count
        turnMean = (Stat $terr).mean
        turnP90 = (Pct $terrAbs 0.9)
        devP50 = (Pct $devs 0.5)
        devP90 = (Pct $devs 0.9)
        maxdev = $maxdev
    }
}

"== $($f.Name)   frames $n   uniPresent $uniPresent   offset $([math]::Round($OffsetDeg,2)) deg   SmoothMs $SmoothMs"
""

$old = SimOut $false $SdGood
$new = SimOut $true $SdGood

$rows = @()
$rows += Metrics $d.az_out 'logged (firmware)'
$rows += Metrics $old 'old fw (snap always)'
$rows += Metrics $new 'Stufe2 (gated snap)'

"{0,-22} {1,7} {2,7} {3,9} {4,9} {5,7} {6,9} {7,8} {8,8} {9,8} {10,7} {11,7}" -f 'variant','JUMPS','nStr','stepP50','stepP95','nTurn','turnMean','turnP90','devP90','devMax','>5all','>10all'
foreach ($r in $rows) {
    "{0,-22} {1,7} {2,7} {3,9:N2} {4,9:N2} {5,7} {6,9:N2} {7,8:N2} {8,8:N2} {9,8:N2} {10,7} {11,7}" -f `
        $r.label, $r.jumps, $r.nStraight, $r.stepP50, $r.stepP95, $r.nTurn, $r.turnMean, $r.turnP90, $r.devP90, $r.maxdev, $r.j5, $r.j10
}
""
"JUMPS/stepP95 = straight driving (v>2, |wheel|<5): what AOG sees as a twitch.  >5all/>10all ="
"the BROADER count of az_out steps > 5 / > 10 deg on ANY moving frame (v>0.3) - the definition"
"azsteps.ps1 uses, i.e. the operator's actual observation.  turnMean/turnP90 = the LAG in"
"real turns. TRUTH = the receiver's own azimuth (att_hdg_deg): the firmware publishes"
"psi - offset, which is exactly that value - AgOpenGPS adds the offset back. A bias here is a"
"delay.  devP90/devMax = overall distance from the receiver's heading (the price of smoothing)."
"($($rows[0].nSkippedImu) frames skipped as IMU-rate frames: -ExclImuRate)"

$diff = @(); for ($k = 0; $k -lt $n; $k++) { $diff += [math]::Abs((Wrap180 ($old[$k] - $d.az_out[$k]))) }
$sc = Stat $diff
""
"self-check |replay(old fw) - az_out|: p50 $([math]::Round($sc.p50,2)) p90 $([math]::Round($sc.p90,2)) max $([math]::Round($sc.max,2)) deg  (small = replay is faithful)"

if ($Sweep) {
    ""
    "uniHdgSdGoodDeg sweep (Stufe 2) - JUMPS and turn lag:"
    "{0,8} {1,7} {2,9} {3,9} {4,9}" -f 'sdGood','JUMPS','stepP95','turnMean','turnP90'
    foreach ($sd in @(0.75, 1.0, 1.5, 2.0)) {
        $a = SimOut $true $sd
        $r = Metrics $a ("sd=" + $sd)
        "{0,8:N2} {1,7} {2,9:N2} {3,9:N2} {4,9:N2}" -f $sd, $r.jumps, $r.stepP95, $r.turnMean, $r.turnP90
    }
}
