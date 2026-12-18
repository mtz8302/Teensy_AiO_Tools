param([string]$Filter = '2026-10-03 16*', [double]$MinV = 1.0, [double]$MaxTurn = 2.0, [switch]$RelaxFix)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# DOES THE HEADING THAT AOG RECEIVES MATCH THE DIRECTION THE MACHINE ACTUALLY TRAVELS?
# ---------------------------------------------------------------------------------
# "The tractor runs diagonally in AOG" = a constant angle between the heading AgOpenGPS
# works with and the real travel direction. This tool measures it directly and, more
# importantly, SPLITS IT BY BRIDGE STATE, because that is where the published heading
# comes from:
#
#   state LIVE            -> pass-through: az_out == att (the receiver's own azimuth), so
#                            the whole offset is applied by AgOpenGPS (dualHeadingOffset)
#   state BRIDGE / COAST  -> the heading comes from the path / IMU / model and is converted
#                            to the antenna azimuth with Config::dualHeadingOffsetDeg
#   state DR / INIT       -> dead reckoning, no measurement
#
# If the machine's real offset is 88.3 deg but Config::dualHeadingOffsetDeg is left at its
# default 90, every NON-passthrough frame is off by 90 - 88.3 = 1.7 deg, and the heading
# jumps between "correct" and "1.7 deg off" as the state changes - which is what a
# diagonally running tractor looks like.
#
# travel direction = the position chord over 0.5 s (like offset_check.ps1), only on
# straight forward driving with qf=fixQ=4 and |wheel| < 5 deg, so the chord is the body
# heading plus the (small) side slip.
#
# Circular mean (atan2 of the summed unit vectors) and R = the resultant length: R near 1
# means a tight, trustworthy distribution, R near 0 means the values are all over the place.
# =================================================================================

function CircMean($a) {
    if ($a.Count -eq 0) { return [double]::NaN }
    $s = 0.0; $c = 0.0
    foreach ($x in $a) { $r = $x * [math]::PI / 180.0; $s += [math]::Sin($r); $c += [math]::Cos($r) }
    return [math]::Atan2($s, $c) * 180.0 / [math]::PI
}
function CircR($a) {
    if ($a.Count -eq 0) { return 0.0 }
    $s = 0.0; $c = 0.0
    foreach ($x in $a) { $r = $x * [math]::PI / 180.0; $s += [math]::Sin($r); $c += [math]::Cos($r) }
    return [math]::Sqrt($s * $s + $c * $c) / $a.Count
}

$files = @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)
if ($files.Count -eq 0) { "no log matches '$Filter.txt'"; return }

foreach ($f in $files) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 50) { continue }
    $n = $d.n
    $mm = 111320.0

    # --- how often is the bridge NOT in pass-through? (all frames, any speed) ---------
    $stateAll = @{}; $srcAll = @{}
    for ($k = 0; $k -lt $n; $k++) {
        $st = [string]$d.str.state[$k]; $sr = [string]$d.str.src[$k]
        if ($stateAll.ContainsKey($st)) { $stateAll[$st]++ } else { $stateAll[$st] = 1 }
        if ($srcAll.ContainsKey($sr)) { $srcAll[$sr]++ } else { $srcAll[$sr] = 1 }
    }

    # --- travel vs published heading, split by state/src -------------------------------
    $g = @{}
    for ($k = 10; $k -lt $n; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if ($d.rev[$k] -ne 0) { continue }                      # forward only
        if ([math]::Abs($d.wheel_deg[$k]) -gt 5) { continue }
        # Fix gate. Default: 11 consecutive RTK frames (qf = fixQ = 4). -RelaxFix also accepts
        # float / no-RTK frames (fixQ >= 1), because the states that matter here - BRIDGE / COAST
        # right after a shadow - are exactly the ones that never have 11 clean RTK frames in a
        # row. With the strict gate they are simply INVISIBLE, which is how "only LIVE has clean
        # frames" in the 21-03 log came about. The relative geometry is RTK-independent
        # (measured 0.5 cm p50 without RTK in 20-35), so the chord stays a valid travel direction.
        $okf = $true
        for ($q = $k - 10; $q -le $k; $q++) {
            if ($RelaxFix) { if ($d.fixQ[$q] -lt 1) { $okf = $false; break } }
            elseif ($d.qf[$q] -ne 4 -or $d.fixQ[$q] -ne 4) { $okf = $false; break }
        }
        if (-not $okf) { continue }
        $i = $k - 5; $j = $k - 10
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $dn1 = ($d.lat[$k] - $d.lat[$i]) * $mm; $de1 = ($d.lon[$k] - $d.lon[$i]) * $mm * $cl
        $dn0 = ($d.lat[$i] - $d.lat[$j]) * $mm; $de0 = ($d.lon[$i] - $d.lon[$j]) * $mm * $cl
        $t1 = [math]::Atan2($de1, $dn1) * 180 / [math]::PI
        $t0 = [math]::Atan2($de0, $dn0) * 180 / [math]::PI
        if ([math]::Abs((Wrap180 ($t1 - $t0))) * 2 -gt $MaxTurn) { continue }
        $tr = Wrap360 $t1
        $key = '{0}/{1}' -f [string]$d.str.state[$k], [string]$d.str.src[$k]
        if (-not $g.ContainsKey($key)) {
            $g[$key] = @{ n = 0
                          az  = New-Object System.Collections.Generic.List[double]
                          att = New-Object System.Collections.Generic.List[double]
                          psi = New-Object System.Collections.Generic.List[double]
                          cog = New-Object System.Collections.Generic.List[double] }
        }
        $e = $g[$key]; $e.n++
        $e.az.Add((Wrap180 ($tr - $d.az_out[$k])))
        $e.att.Add((Wrap180 ($tr - $d.att_hdg_deg[$k])))
        $e.psi.Add((Wrap180 ($tr - $d.psi_deg[$k])))
        $e.cog.Add((Wrap180 ($tr - $d.cog_deg[$k])))
    }
    $tot = 0; foreach ($key in $g.Keys) { $tot += $g[$key].n }
    if ($tot -lt 20) { Write-Host ("[skip] {0} - only {1} straight clean frames" -f $f.Name, $tot); continue }

    ''; '================ {0}   ({1} frames)' -f $f.Name, $n
    '   state over ALL frames: ' + (($stateAll.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $n) }) -join '   ')
    '   src   over ALL frames: ' + (($srcAll.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $n) }) -join '   ')
    '   frame gate: ' + $(if ($RelaxFix) { 'fixQ >= 1  (RelaxFix - includes no-RTK / float)' } else { 'qf = fixQ = 4  (RTK only)' })
    ''
    '   {0,-16} {1,5} {2,7} | {3,8} {4,5} | {5,8} | {6,8} | {7,8}' -f 'state/src', 'n', 'share', 'travel-az', 'R', 'travel-att', 'travel-psi', 'travel-cog'
    foreach ($key in ($g.Keys | Sort-Object { -$g[$_].n })) {
        $e = $g[$key]
        '   {0,-16} {1,5} {2,6:N1}% | {3,7:N2} {4,5:N2} | {5,7:N2} | {6,7:N2} | {7,7:N2}' -f `
            $key, $e.n, (100.0 * $e.n / $tot), (CircMean $e.az), (CircR $e.az), (CircMean $e.att), (CircMean $e.psi), (CircMean $e.cog)
    }

    # --- overall + the raw configuration values of this log ---------------------------
    $allAz = New-Object System.Collections.Generic.List[double]
    $allCog = New-Object System.Collections.Generic.List[double]
    foreach ($key in $g.Keys) {
        foreach ($x in $g[$key].az)  { $allAz.Add($x) }
        foreach ($x in $g[$key].cog) { $allCog.Add($x) }
    }
    $mt = @(); $sl = @(); $pt = @(); $rl = @()
    for ($k = 0; $k -lt $n; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if (-not [double]::IsNaN($d.mount_deg[$k])) { $mt += $d.mount_deg[$k] }
        if (-not [double]::IsNaN($d.slip_deg[$k]))  { $sl += $d.slip_deg[$k] }
        if (-not [double]::IsNaN($d.uni_pitch[$k])) { $pt += $d.uni_pitch[$k] }
        if (-not [double]::IsNaN($d.roll_deg[$k]))  { $rl += $d.roll_deg[$k] }
    }
    $oa = CircMean $allAz
    ''
    '   ALL straight clean frames ({0}): travel-az {1:N2}  (R {2:N2})   <- the offset AgOpenGPS has to carry' -f $tot, $oa, (CircR $allAz)
    '   travel-cog {0:N2}   (should be ~0: the chord IS the travel direction)' -f (CircMean $allCog)
    if ($mt.Count -gt 10) { '   mount_deg  (firmware-measured offset) p50 {0,7:N2}  p10 {1,6:N2}  p90 {2,6:N2}' -f (Pct $mt 0.5), (Pct $mt 0.1), (Pct $mt 0.9) }
    if ($sl.Count -gt 10) { '   slip_deg   (bridge side-slip estimate) p50 {0,7:N2}  p10 {1,6:N2}  p90 {2,6:N2}' -f (Pct $sl 0.5), (Pct $sl 0.1), (Pct $sl 0.9) }
    if ($pt.Count -gt 10) { '   uni_pitch  (raw baseline elevation)     p50 {0,7:N2}  p10 {1,6:N2}  p90 {2,6:N2}' -f (Pct $pt 0.5), (Pct $pt 0.1), (Pct $pt 0.9) }
    if ($rl.Count -gt 10) { '   roll_deg   (raw dual-antenna roll)      p50 {0,7:N2}  p10 {1,6:N2}  p90 {2,6:N2}' -f (Pct $rl 0.5), (Pct $rl 0.1), (Pct $rl 0.9) }
    ''
    '   interpretation: if travel-az differs between the LIVE rows and the BRIDGE/COAST rows,'
    '   the conversion constant Config::dualHeadingOffsetDeg is wrong for the non-passthrough'
    '   states. The value that fixes it is the offset AOG already uses (leave AOG alone and'
    '   make the firmware agree): the number in the ALL row above.'

}

