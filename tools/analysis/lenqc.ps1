param([string]$Filter = '2026-10-0*')
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# IS THE SOLVED BASELINE LENGTH A GOOD QUALITY YARDSTICK, OR IS hdgstddev BETTER?
# ---------------------------------------------------------------------------------
# Operator fact: the REAL antenna distance is ~0.72 m. That makes |len - 0.72|
# a DIRECT physical error measure - IF the solved length were trustworthy.
#
# The yardstick is scored against the TRUTH = the actual heading stepiness of the
# frame, |dAtt|/dt in deg/s while driving. A good quality signal must rank the
# stepy frames (|dAtt| > 5 deg/s) as BAD and the calm ones as GOOD.
#   AUC via Mann-Whitney: 1.0 = perfect separation, 0.5 = coin flip.
#
#   .\lenqc.ps1 -Filter '2026-10-03*'
#   .\lenqc.ps1 -Filter '2026-10-02 16*'
# =================================================================================
function Auc($score, $isBad) {
    $g = @(); $b = @()
    for ($i = 0; $i -lt $score.Count; $i++) {
        if ([double]::IsNaN($score[$i]) -or [double]::IsNaN($isBad[$i])) { continue }
        if ($isBad[$i]) { $b += $score[$i] } else { $g += $score[$i] }
    }
    if ($g.Count -eq 0 -or $b.Count -eq 0) { return [double]::NaN }
    $gS = @($g | Sort-Object); $bS = @($b | Sort-Object)
    # With score = "how BAD does this signal call the frame", the AUC is
    # P(score_bad > score_good). Count that directly.
    $wins = 0.0; $total = [double]($gS.Count * $bS.Count)
    foreach ($x in $gS) {
        $lo = 0; $hi = $bS.Count
        while ($lo -lt $hi) { $m = [int][math]::Floor(($lo + $hi) / 2); if ($bS[$m] -le $x) { $lo = $m + 1 } else { $hi = $m } }
        $le = $lo              # number of b <= x
        $hi2 = $lo
        while ($hi2 -lt $bS.Count -and $bS[$hi2] -eq $x) { $hi2++ }
        $eq = $hi2 - $le       # number of b == x
        $wins += ($bS.Count - $le) + 0.5 * $eq
    }
    return $wins / $total
}

$PHYS = 0.72
$swAll = [Diagnostics.Stopwatch]::StartNew()
$files = @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)
if ($files.Count -eq 0) { Write-Host "no log matches '$Filter.txt'"; return }

foreach ($f in $files) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { Write-Host ("[skip] {0}: {1}" -f $f.Name, $_.Exception.Message); continue }
    if ($null -eq $d -or $d.n -lt 50) { continue }
    $n = $d.n
    $hasLen = ($null -ne $d.baseline_m)
    $hasSd  = ($null -ne $d.uni_hdgsd)
    $hasDev = ($null -ne $d.baseline_dev_pct)

    $step = New-Object double[] $n; $bad = New-Object bool[] $n
    $lenErr = New-Object double[] $n; $sdScore = New-Object double[] $n
    $devScore = New-Object double[] $n
    # truth #2 uses a RESTRICTED population (v > 1.5 m/s); NaN masks the rest so the
    # AUC is computed on driving frames only and is not diluted by standstill frames.
    $bad2 = New-Object bool[] $n
    $lenErr2 = New-Object double[] $n; $sdScore2 = New-Object double[] $n
    $devScore2 = New-Object double[] $n
    $sdcg = New-Object double[] $n
    $has2 = $false; $nBad2 = 0
    $hasStep = 0
    for ($k = 1; $k -lt $n; $k++) {
        $step[$k] = [double]::NaN; $bad[$k] = $false
        $lenErr[$k] = [double]::NaN; $sdScore[$k] = [double]::NaN
        $devScore[$k] = [double]::NaN
        $bad2[$k] = $false
        $lenErr2[$k] = [double]::NaN; $sdScore2[$k] = [double]::NaN
        $devScore2[$k] = [double]::NaN
        $sdcg[$k] = [double]::NaN
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -ge 0.05 -and $dt -le 0.15 -and $d.v_mps[$k] -gt 0.3) {
            $s = [math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1]))) / $dt
            if (-not [double]::IsNaN($s)) { $step[$k] = $s; $bad[$k] = ($s -gt 5.0); $hasStep++ }
        }
        if ($hasLen -and $d.baseline_m[$k] -gt 0.01) {
            $lenErr[$k] = [math]::Abs($d.baseline_m[$k] - $PHYS) / $PHYS   # 0 = perfect
        }
        if ($null -ne $d.baseline_dev_pct) { $devScore[$k] = [math]::Abs($d.baseline_dev_pct[$k]) }
        if ($hasSd) { $sdScore[$k] = $d.uni_hdgsd[$k] }
        # truth #2 (pass 1): the SIGNED attitude-vs-COG difference, while driving only.
        if ($null -ne $d.cog_deg -and $d.v_mps[$k] -gt 1.5) {
            $sdcg[$k] = Wrap180 ($d.att_hdg_deg[$k] - $d.cog_deg[$k])
        }
    }

    # truth #2 (pass 2): a CONSTANT att-vs-COG offset (mount/sidehill/crab) is normal -
    # what indicates a real heading error is a frame JUMPING away from that baseline.
    $dg = @(); for ($k = 0; $k -lt $n; $k++) { if (-not [double]::IsNaN($sdcg[$k])) { $dg += $sdcg[$k] } }
    if ($dg.Count -ge 40) {
        $med = Pct $dg 0.5
        for ($k = 0; $k -lt $n; $k++) {
            if ([double]::IsNaN($sdcg[$k])) { continue }
            if ([math]::Abs((Wrap180 ($sdcg[$k] - $med))) -gt 5.0) {
                $bad2[$k] = $true; $nBad2++
                $lenErr2[$k] = $lenErr[$k]; $sdScore2[$k] = $sdScore[$k]; $devScore2[$k] = $devScore[$k]
            } else {
                $lenErr2[$k] = $lenErr[$k]; $sdScore2[$k] = $sdScore[$k]; $devScore2[$k] = $devScore[$k]
            }
        }
        $has2 = (($dg.Count - $nBad2) -ge 20 -and $nBad2 -ge 20)
    }
    if ($hasStep -lt 30) { continue }

    ''; '================ {0}' -f $f.Name
    '   frames {0}   scored {1}   cols {2}   hasLen={3} hasHdgSD={4}' -f $n, $hasStep, $d.names.Count, $hasLen, $hasSd


    # --- 1. how good IS the length itself, split by fixQuality? -------------------
    if ($hasLen) {
        $all = @(); $fx = @(); $fl = @()
        for ($k = 0; $k -lt $n; $k++) {
            $x = $d.baseline_m[$k]
            if ([double]::IsNaN($x) -or $x -le 0.01) { continue }
            $all += $x
            if ($d.fixQ[$k] -eq 4) { $fx += $x } elseif ($d.fixQ[$k] -ge 1) { $fl += $x }
        }
        function Fmt($a, $lbl) {
            if ($a.Count -lt 5) { return "   $lbl n=$($a.Count) (too few)" }
            $p = Pct $a 0.5
            $in5 = 100.0 * @($a | Where-Object { [math]::Abs($_ - $PHYS) / $PHYS -le 0.05 }).Count / $a.Count
            return ('   {0} n={1,5}  p50 {2:N3} m  err {3,6:N1} %  |err|<=5%: {4,5:N1} %' -f $lbl, $a.Count, $p, (100.0 * ($p - $PHYS) / $PHYS), $in5)
        }
        Fmt $all 'all      '
        Fmt $fx  'fixQ=4   '
        Fmt $fl  'fixQ 1-3 '
    }

    # --- 2. separation against the ACTUAL heading stepiness ----------------------
    if ($hasStep -gt 0) {
        $nBad = 0; for ($k = 0; $k -lt $n; $k++) { if ($bad[$k]) { $nBad++ } }
        '   truth: {0} frames |dAtt|>5 deg/s ({1:N1} %)   -> what separates them?' -f $nBad, (100.0 * $nBad / [math]::Max(1, $hasStep))
        if ($hasLen) { '     AUC  length error |len-0.72|/0.72      {0:N3}' -f (Auc $lenErr $bad) }
        if ($hasSd)  { '     AUC  receiver hdgstddev (deg)         {0:N3}' -f (Auc $sdScore $bad) }
        if ($hasDev) { '     AUC  -> but the GATE reads |baseline_dev_pct| {0:N3}  <- vs the LEARNED ref, not 0.72' -f (Auc $devScore $bad) }
        # hdgstddev as an absolute gate: how many stepy frames does a cut catch?
        if ($hasSd) {
            foreach ($th in @(1.0, 2.0, 3.0, 5.0, 10.0)) {
                $tp = 0; $fp = 0; $tn = 0; $fn = 0
                for ($k = 0; $k -lt $n; $k++) {
                    if ($step[$k] -eq 0 -or [double]::IsNaN($step[$k])) { continue }
                    $flag = ($sdScore[$k] -le 0) -or ($sdScore[$k] -gt $th)
                    if ($bad[$k] -and $flag) { $tp++ } elseif ($bad[$k]) { $fn++ }
                    elseif ($flag) { $fp++ } else { $tn++ }
                }
                if (($tp + $fn) -gt 0) {
                    '     hdgSD>{0,4:N0} gate: catches {1,4}/{2,-4} stepy ({3,5:N1} %)  false-alarm {4,4}/{5,-4} calm ({6,5:N1} %)' -f `
                        $th, $tp, ($tp + $fn), (100.0 * $tp / [math]::Max(1, ($tp + $fn))), $fp, ($fp + $tn), (100.0 * $fp / [math]::Max(1, ($fp + $tn)))
                }
            }
        }
        # --- second, INDEPENDENT truth: the dual-antenna heading vs COG -----------
        if ($has2) {
            ''
            '   truth #2 (INDEPENDENT of the dual antenna): att jumps >5 deg off the att-vs-COG baseline while driving: {0} of {1} driving frames' -f $nBad2, $dg.Count
            if ($hasLen) { '     AUC  length error |len-0.72|/0.72      {0:N3}' -f (Auc $lenErr2 $bad2) }
            if ($hasSd)  { '     AUC  receiver hdgstddev (deg)         {0:N3}' -f (Auc $sdScore2 $bad2) }
            if ($hasDev) { '     AUC  gate |baseline_dev_pct|         {0:N3}' -f (Auc $devScore2 $bad2) }
        }
    }

    # --- 3. the decisive contamination test --------------------------------------
    # Frames the receiver ITSELF calls clean (hdgSD <= 1) - does the length still
    # condemn them? If yes, the length is rejecting good measurements.
    if ($hasLen -and $hasSd) {
        $cleanN = 0; $cleanBadLen = 0; $cleanBadRef = 0; $cleanLen = @()
        for ($k = 0; $k -lt $n; $k++) {
            if ($d.fixQ[$k] -ne 4) { continue }
            $sd = $d.uni_hdgsd[$k]
            if ([double]::IsNaN($sd) -or $sd -le 0 -or $sd -gt 1.0) { continue }
            $x = $d.baseline_m[$k]
            if ([double]::IsNaN($x) -or $x -le 0.01) { continue }
            $cleanN++; $cleanLen += $x
            if ([math]::Abs($x - $PHYS) / $PHYS -gt 0.05) { $cleanBadLen++ }
            if ($hasDev -and [math]::Abs($d.baseline_dev_pct[$k]) -gt 5.0) { $cleanBadRef++ }
        }
        if ($cleanN -gt 0) {
            '   receiver says CLEAN (fixQ=4, hdgSD<=1): {0} frames, p50 len {1:N3} m' -f $cleanN, (Pct $cleanLen 0.5)
            '     of those, length outside +-5 % of 0.72 (TRUTH)   : {0} ({1:N1} %)' -f $cleanBadLen, (100.0 * $cleanBadLen / $cleanN)
            '     -> would the GATE really lose them? |dev_pct|>5 vs LEARNED ref: {0} ({1:N1} %)  <== THE CONTAMINATION' -f $cleanBadRef, (100.0 * $cleanBadRef / $cleanN)
        }
    }
}

