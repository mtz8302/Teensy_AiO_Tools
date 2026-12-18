param([string]$Filter = '2026-10-02 16-27*', [double]$MinV = 0.4, [double]$DiagThr = 8.0)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# "After the K-turn the tractor drives DIAGONALLY in AOG" - that happens when the heading
# AOG receives is not the vehicle's real body heading. Direct test:
#
#   pathDir[k] = bearing of the travel direction from two consecutive positions
#                (independent of psi, of the attitude and of every filter), smoothed over
#                7 frames so that one noisy fix cannot decide the verdict
#   published  = az_out + dualHeadingOffsetDeg = the BODY heading AgOpenGPS reconstructs
#   gap        = wrap180(published - pathDir) -> 0 driving FORWARD on the track,
#                                            180 driving REVERSED (the front axis does not
#                                            turn around) -> diagonal = anything else
#
# Also: the firmware's own rev flag against the position truth, and the pass-through
# invariant psi_att (psi minus the attitude-derived body heading), which MUST stay constant -
# a drift there is exactly "the heading AOG gets no longer matches the vehicle".
#
#   .\reverse_consistency.ps1 -Filter '2026-10-02 16-27*'
# ---------------------------------------------------------------------------------
function Bearing($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    if (($mN -eq 0) -and ($mE -eq 0)) { return [double]::NaN }
    return (Wrap360 ([math]::Atan2($mE, $mN) * 57.29577951308232))
}
function DistM($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    return [math]::Sqrt($mN * $mN + $mE * $mE)
}
$f = Get-ChildItem -File -Filter "$Filter.txt" | Select-Object -First 1
if ($null -eq $f) { Write-Host "no log matches '$Filter.txt'"; return }
$d = Read-HrLog $f.FullName
$n = $d.n
$offset = 90.0
$ss = 0.0; $cc = 0.0; $m = 0
for ($k = 0; $k -lt $n; $k++) {
    if ($d.qf[$k] -ne 4 -or $d.psi_deg[$k] -eq 0.0 -or $d.az_out[$k] -eq 0.0) { continue }
    $r = (Wrap180 ($d.psi_deg[$k] - $d.az_out[$k])) * 0.017453292519943295
    $ss += [math]::Sin($r); $cc += [math]::Cos($r); $m++
}
if ($m -gt 10) { $offset = Wrap360 ([math]::Atan2($ss, $cc) * 57.29577951308232) }
$pathDir = New-Object double[] $n
$dist = New-Object double[] $n
for ($k = 1; $k -lt $n; $k++) {
    $dist[$k] = (DistM $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
    $pathDir[$k] = (Bearing $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
}
"== {0}   frames {1}   offset used {2:N2} deg" -f $f.Name, $n, $offset
$chS = New-Object double[] $n
for ($k = 3; $k -lt $n - 3; $k++) {
    $s1 = 0.0; $c1 = 0.0
    for ($q = $k - 3; $q -le $k + 3; $q++) {
        if ([double]::IsNaN($pathDir[$q])) { continue }
        $r = $pathDir[$q] * 0.017453292519943295; $s1 += [math]::Sin($r); $c1 += [math]::Cos($r)
    }
    $chS[$k] = (Wrap360 ([math]::Atan2($s1, $c1) * 57.29577951308232))
}
$truthRev = New-Object bool[] $n
$steady = New-Object bool[] $n
for ($k = 4; $k -lt $n - 4; $k++) {
    if ($dist[$k] -lt ($MinV * 0.1)) { continue }
    $g = [math]::Abs((Wrap180 ((Wrap360 ($d.az_out[$k] + $offset)) - $chS[$k])))
    $truthRev[$k] = ($g -gt 90.0)
    $steady[$k] = ([math]::Abs((Wrap180 ($chS[$k] - $chS[$k - 1]))) -le 3.0)
}
$revF = 0; $fwd = 0; $rev = 0; $mis = 0
for ($k = 4; $k -lt $n - 4; $k++) {
    if (-not $steady[$k]) { continue }
    if ([int]$d.rev[$k] -eq 1) { $revF++ }
    if ($truthRev[$k]) { $rev++ } else { $fwd++ }
    if (([int]$d.rev[$k] -eq 1) -ne $truthRev[$k]) { $mis++ }
}
''
'steady frames: {0}   truth forward {1} / reverse {2}' -f ($revF + $fwd), $fwd, $rev
'firmware rev flag set in {0} frames; MISMATCH against the position truth in {1} frames ({2:N1} %)' -f $revF, $mis, (100.0 * $mis / [math]::Max(1, $fwd + $rev))

# --- the DIAGONAL measure on the steady reverse frames -----------------------------
$revIdx = @()
for ($k = 4; $k -lt $n - 4; $k++) { if ($truthRev[$k] -and $steady[$k] -and -not [double]::IsNaN($chS[$k])) { $revIdx += $k } }
$fwdIdx = @()
for ($k = 4; $k -lt $n - 4; $k++) { if (-not $truthRev[$k] -and $steady[$k] -and -not [double]::IsNaN($chS[$k])) { $fwdIdx += $k } }
function Diag($arr) {
    $o = @()
    foreach ($k in $arr) {
        $g = [math]::Abs((Wrap180 ((Wrap360 ($d.az_out[$k] + $offset)) - $chS[$k])))
        if ($g -gt 90.0) { $g = 180.0 - $g }
        $o += $g
    }
    return $o
}
if ($revIdx.Count -gt 5) {
    $gR = Diag $revIdx
    $pR = @($revIdx | ForEach-Object { [math]::Abs($d.psi_att[$_]) })
    ''
    'DIAGONAL on steady REVERSE frames (n={0}): |published body heading - track direction|' -f $revIdx.Count
    '   p50 {0:N2}  p90 {1:N2}  p99 {2:N2}  max {3:N2} deg   > {4:N0} deg in {5} frames ({6:N1} %)' -f `
        (Pct $gR 0.5), (Pct $gR 0.9), (Pct $gR 0.99), (($gR | Measure-Object -Maximum).Maximum), $DiagThr, `
        (@($gR | Where-Object { $_ -gt $DiagThr }).Count), (100.0 * (@($gR | Where-Object { $_ -gt $DiagThr }).Count) / $gR.Count)
    '   pass-through invariant |psi - attitude body heading|: p50 {0:N2} p99 {1:N2} max {2:N2} deg (must be ~0)' -f `
        (Pct $pR 0.5), (Pct $pR 0.99), (($pR | Measure-Object -Maximum).Maximum)
}
if ($fwdIdx.Count -gt 5) {
    $gF = Diag $fwdIdx
    ''
    'DIAGONAL on steady FORWARD frames (n={0}):' -f $fwdIdx.Count
    '   p50 {0:N2}  p90 {1:N2}  p99 {2:N2}  max {3:N2} deg   > {4:N0} deg in {5} frames ({6:N1} %)' -f `
        (Pct $gF 0.5), (Pct $gF 0.9), (Pct $gF 0.99), (($gF | Measure-Object -Maximum).Maximum), $DiagThr, `
        (@($gF | Where-Object { $_ -gt $DiagThr }).Count), (100.0 * (@($gF | Where-Object { $_ -gt $DiagThr }).Count) / $gF.Count)
}
''
'BOUND CHECK (R4): how far is the KINEMATIC bound below the MEASURED attitude rate?'
'   kinBound = 57.3*v*tan(|wheel|+2)/2.14 + 2  [deg/s]   (what the firmware used before)'
'   attRate  = |d att/dt| between two consecutive frames (what the receiver says it did)'
$kb = @(); $ar = @(); $rat = @()
foreach ($k in $revIdx) {
    $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
    if (($dt -lt 0.05) -or ($dt -gt 0.15)) { continue }
    if ($d.qf[$k] -ne 4 -or $d.qf[$k - 1] -ne 4) { continue }
    $r = [math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1]))) / $dt
    $whR = [math]::Abs($d.wheel_deg[$k]) + 2.0
    $b = 57.29577951308232 * $d.v_mps[$k] * [math]::Tan($whR * 0.017453292519943295) / 2.14 + 2.0
    $ar += $r; $kb += $b
    if ($b -gt 0) { $rat += ($r / $b) }
}
if ($rat.Count -gt 3) {
    '   n={0} frames with qf=4 in the reverse phase' -f $rat.Count
    '   measured attitude rate : p50 {0:N1}  p90 {1:N1}  max {2:N1} deg/s' -f (Pct $ar 0.5), (Pct $ar 0.9), (($ar | Measure-Object -Maximum).Maximum)
    '   kinematic bound        : p50 {0:N1}  p90 {1:N1}  max {2:N1} deg/s' -f (Pct $kb 0.5), (Pct $kb 0.9), (($kb | Measure-Object -Maximum).Maximum)
    '   ratio measured/bound   : p50 {0:N2}  p90 {1:N2}  max {2:N2}   (1.00 = the bound was just enough)' -f (Pct $rat 0.5), (Pct $rat 0.9), (($rat | Measure-Object -Maximum).Maximum)
    '   -> rateLimitAttFactor must be > p90 of that ratio; the implemented default is 1.25.'
}
''
'worst 15 diagonal frames (reverse + forward together):'
'        t      v  rev dirchg |  az_out+off    track   diag  psi_att    att    psi     yr  qf  gain  innov rl_allow rlclip  wq yzero src     rej'
$all = @($revIdx + $fwdIdx)
if ($all.Count -gt 5) {
    $w = @($all | Sort-Object { -[math]::Abs((Wrap180 ((Wrap360 ($d.az_out[$_] + $offset)) - $chS[$_]))) } | Select-Object -First 15)
    foreach ($k in $w) {
        $pub = (Wrap360 ($d.az_out[$k] + $offset))
        $g = [math]::Abs((Wrap180 ($pub - $chS[$k]))); if ($g -gt 90.0) { $g = 180.0 - $g }
        '{0,8:N1} {1,5:N2} {2,4} {3,6} | {4,11:N1} {5,7:N1} {6,5:N1} {7,8:N2} {8,6:N1} {9,7:N1} {10,5:N1} {11,2} {12,5:N2} {13,6:N1} {14,8:N1} {15,6} {16,4} {17,4} {18,-6} {19,-7}' -f `
            ($d.t[$k] / 1000.0), $d.v_mps[$k], [int]$d.rev[$k], [int]$d.dirchg[$k], $pub, $chS[$k], $g, `
            $d.psi_att[$k], $d.att_hdg_deg[$k], $d.psi_deg[$k], $d.yr[$k], $d.qf[$k], $d.gain[$k], $d.innov[$k], `
            $d.rl_allowed[$k], [int]$d.rl_clip[$k], [int]$d.wq[$k], [int]$d.yaw_zeroed[$k], $d.str.src[$k], $d.str.rej[$k]
    }
}
''
'gain = the fraction of the innovation that reached psi (rate limiter), rl_allow = the rate'
'bound it was clipped to (deg/s), rlclip = it HAD to clip, wq = wheel-angle quality,'
'yzero = the kinematic model was switched off. Together they name the blocking stage.'