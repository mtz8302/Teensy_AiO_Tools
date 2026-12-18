param([string]$Filter = '2026-10-0*')
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# BASELINE-REFERENCE FIX SIMULATOR  (offline, touches no firmware)
# ---------------------------------------------------------------------------------
# Replays the learn/judge block HeadingBridge.cpp:580-603 over real logs so the
# candidates are compared on the SAME frames instead of on opinion.
#
# The firmware logic that is reproduced:
#   * only frames with baselineLengthM > 0.01 enter the block (rejects of the earlier
#     gates never reach it) - approximated here by fixQuality >= 4, which is the learn
#     gate on HeadingBridge.cpp:1051,
#   * physicalBaselineM > 0.1  -> reference = that value, no learning,
#   * otherwise the reference is a RUNNING MEAN over the first baselineLearnFrames
#     (100) frames and is never revised,
#   * judged once baselineLearnCount >= 100; reject if |100*(len-ref)/ref| > tol.
#
#   candidate    what it changes
#   base5        TODAY: running mean over 100 frames, reject |dev| > 5 %
#   base15/20    only Config::baselineTolPct raised (the "one-line" candidate D)
#   med100       robust learn: MEDIAN of the first 100 frames instead of a mean
#   med100r      med100 + re-learn (reset the learn window) after 600 consecutive
#                rejects - 60 s at 10 Hz - so a poisoned reference heals itself
#   abs5/abs15   reference BOUND to Config::physicalBaselineM = 0.72 m, no learning
#
# Metrics per log and candidate:
#   judged   frames that reached the judge
#   rej%     share thrown away
#   clean    receiver-clean frames (fixQ=4 and 0 < hdgSD <= 1): the frames the operator
#            SEES as wobble when they get thrown away
#   loss%    share of those clean frames thrown away  <- must be small
#   kP50/kP90  |len-0.72|/0.72 over the KEPT frames - what the gate lets through
# =================================================================================
$PHYS = 0.72

function Sim([object]$d, [string]$mode, [double]$tol, [double]$ref0) {
    $n = $d.n
    $hasSd = ($null -ne $d.uni_hdgsd)
    $ref = 0.0; $lc = 0; $win = $null; $hold = 0; $relearning = $false
    $rej = 0; $judged = 0
    $cleanN = 0; $cleanRej = 0
    $keptErr = New-Object System.Collections.Generic.List[double]
    $hist = New-Object System.Collections.Generic.List[bool]
    for ($k = 0; $k -lt $n; $k++) {
        $len = $d.baseline_m[$k]
        if ([double]::IsNaN($len) -or $len -le 0.01) { continue }
        $eligible = ($d.fixQ[$k] -ge 4)
        $clean = $eligible
        if ($clean -and $hasSd) { $s = $d.uni_hdgsd[$k]; $clean = ($s -gt 0 -and $s -le 1.0) }

        # --- reference ----------------------------------------------------------
        if ($relearning) {
            if ($eligible) {
                if ($null -eq $win) { $win = New-Object System.Collections.Generic.List[double] }
                $win.Add($len)
                if ($win.Count -ge 100) { $ref = Pct $win 0.5; $lc = 100; $relearning = $false; $win = $null }
            }
        } elseif ($mode -eq 'abs5' -or $mode -eq 'abs15') {
            $ref = $PHYS; $lc = 100
        } elseif ($mode -like 'base*') {
            if ($eligible -and $lc -lt 100) { $ref += ($len - $ref) / ($lc + 1); $lc++ }
        } elseif ($mode -like 'med*') {
            if ($eligible -and $lc -lt 100) {
                if ($null -eq $win) { $win = New-Object System.Collections.Generic.List[double] }
                $win.Add($len)
                if ($win.Count -ge 100) { $ref = Pct $win 0.5; $lc = 100 }
            }
        } else {
            # cont* : the bridge is ALREADY past the learn window and carries the reference
            # it learned BEFORE the log began - the realistic, observed state.
            $ref = $ref0; $lc = 100
        }

        # --- judge --------------------------------------------------------------
        $r = $false
        if ($lc -ge 100 -and $ref -gt 0.01) {
            $judged++
            $r = ([math]::Abs(100.0 * ($len - $ref) / $ref) -gt $tol)
        }
        if (($mode -eq 'contrl5' -or $mode -eq 'contrl10' -or $mode -eq 'med100r') -and $lc -ge 100) {
            if ($r) { $hold++ } else { $hold = 0 }
            if ($hold -ge 600) { $ref = 0.0; $lc = 0; $win = $null; $hold = 0; $relearning = $true }
        }
        # contrc* : self-healing WITHOUT a config field. A permanently wrong reference shows
        # up as a SUSTAINED reject rate, not as CONSECUTIVE rejects - a stray accepted frame
        # resets a consecutive counter, which is why contrl* never fired above. Track the
        # last 300 judged frames and re-learn the median once 90 % of them were rejected.
        if (($mode -eq 'contrc5' -or $mode -eq 'contrc10') -and $lc -ge 100) {
            $hist.Add($r)
            if ($hist.Count -gt 300) { $hist.RemoveAt(0) }
            if ($hist.Count -ge 300) {
                $rc = 0; foreach ($x in $hist) { if ($x) { $rc++ } }
                if ($rc -ge 270) { $ref = 0.0; $lc = 0; $win = $null; $hold = 0; $relearning = $true; $hist.Clear() }
            }
        }
        if ($clean) { $cleanN++; if ($r) { $cleanRej++ } }
        if ($r) { $rej++ } elseif ($lc -ge 100) { $keptErr.Add([math]::Abs($len - $PHYS) / $PHYS) }
    }
    $kept = $judged - $rej
    [pscustomobject]@{
        mode     = $mode
        tol      = $tol
        judged   = $judged
        rej      = $rej
        rejPct   = 100.0 * $rej / [math]::Max(1, $judged)
        cleanN   = $cleanN
        cleanRej = $cleanRej
        lossPct  = 100.0 * $cleanRej / [math]::Max(1, $cleanN)
        kept     = $kept
        kP50     = $keptErr.Count
        k50      = if ($keptErr.Count -gt 0) { 100.0 * (Pct $keptErr 0.5) } else { [double]::NaN }
        k90      = if ($keptErr.Count -gt 0) { 100.0 * (Pct $keptErr 0.9) } else { [double]::NaN }
    }
}


$files = @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)
if ($files.Count -eq 0) { Write-Host "no log matches '$Filter.txt'"; return }

$CFGS = @(
    @('base5', 5.0), @('base15', 15.0), @('base20', 20.0),
    @('med100', 5.0),
    @('cont5', 5.0), @('cont15', 15.0), @('cont20', 20.0),
    @('contrl5', 5.0), @('contrl10', 10.0),
    @('contrc5', 5.0), @('contrc10', 10.0),
    @('abs5', 5.0), @('abs15', 15.0)
)

foreach ($f in $files) {
    $d = $null
    try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName }
    catch { Write-Host ("[skip] {0}: {1}" -f $f.Name, $_.Exception.Message); continue }
    if ($null -eq $d -or $d.n -lt 50) { continue }
    $anyLen = $false
    if ($null -ne $d.baseline_m) {
        for ($k = 0; $k -lt $d.n; $k++) { if ($d.baseline_m[$k] -gt 0.01) { $anyLen = $true; break } }
    }
    if (-not $anyLen) { Write-Host ("[skip] {0} - no baseline length logged" -f $f.Name); continue }

    # The reference the bridge ALREADY held when the log started, recovered from the log
    # itself: devPct = 100*(len-ref)/ref  ->  ref = len / (1 + devPct/100). The cont* and
    # contrl* candidates carry it in, which is what actually happened on 2026-10-03.
    # The MEDIAN over the whole log is taken, not the first frames: a log that starts
    # inside the learn window has devPct ~ 0 there (ref == running mean == current len)
    # and would report the solved length as if it were the reference.
    $r0 = New-Object System.Collections.Generic.List[double]
    if ($null -ne $d.baseline_dev_pct) {
        for ($k = 0; $k -lt $d.n; $k++) {
            $bm = $d.baseline_m[$k]
            if ($bm -gt 0.01 -and [math]::Abs($d.baseline_dev_pct[$k]) -gt 0.0001) {
                $r0.Add($bm / (1.0 + $d.baseline_dev_pct[$k] / 100.0))
            }
        }
    }
    if ($r0.Count -lt 5) { for ($k = 0; $k -lt $d.n; $k++) { if ($d.baseline_m[$k] -gt 0.01) { $r0.Add($d.baseline_m[$k]) } } }
    $ref0 = Pct $r0 0.5
    if ([double]::IsNaN($ref0)) { $ref0 = $PHYS }

    ''; '================ {0}' -f $f.Name
    '   carried-in reference (recovered from the log) ref0 = {0:N3} m  -> {1:N1} % off the true {2:N2} m' -f $ref0, (100.0 * ($ref0 - $PHYS) / $PHYS), $PHYS
    '  {0,-9} {1,5} {2,7} {3,7} {4,7} {5,7} {6,7} {7,8} {8,8}' -f `
        'mode', 'tol%', 'judged', 'rej%', 'clean', 'loss%', 'kept', 'keepP50', 'keepP90'
    foreach ($cfg in $CFGS) {
        $s = Sim $d $cfg[0] $cfg[1] $ref0
        '  {0,-9} {1,5:N0} {2,7} {3,6:N1}% {4,7} {5,6:N1}% {6,7} {7,7:N1}% {8,7:N1}%' -f `
            $s.mode, $s.tol, $s.judged, $s.rejPct, $s.cleanN, $s.lossPct, $s.kept, $s.k50, $s.k90
    }
}
