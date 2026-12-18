param([string]$Log, [double]$Offset = 90.0, [double]$WqLow = 30.0, [double]$RollEnv = 25.0,
      [double]$Gain = 0.5, [int]$TopN = 8)
# ============================================================================
# What-if replay for P1 (operator request 2026-09-30: prove the effect on the
# LOGS before changing code).
# PowerShell warning: variable names are case-INSENSITIVE, so the frame list
# ($FRAMES) and the loop variable ($fr) must not share a name.
#
#  P1a  frames rejected as "rollEnv": was their HEADING usable? Judged
#       frame-wise against the VTG course (v >= 0.8 m/s) and the position
#       chord (travel direction) plus the heading's own stability.
#  P1b  wq < WqLow -> the wheel angle is unusable, so the model must not invent
#       yaw. Simulated: psi <- psi + Gain*(measurement_body - psi),
#       measurement = att + Offset (HPR valid) else cog + slip.
#
# Columns (0-based after "HR,"): 4 v, 5 cog, 6 att, 7 roll, 8 hdQ, 9 sats,
# 10 fixQ, 11 wheel, 12 psi, 13 sigma, 15 src, 16 state, 24 slip, 27 rej,
# 56 yr, 57 wq
# ============================================================================
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$L = $t -split '<\r><\n>', 0, 'SimpleMatch'
$FRAMES = New-Object System.Collections.Generic.List[object]
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $FRAMES.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; cog = [double]$g[5]; att = [double]$g[6]; roll = [double]$g[7]
            hdQ = [int]$g[8]; sats = [int]$g[9]; fixQ = [int]$g[10]; wheel = [double]$g[11]
            psi = [double]$g[12]; sigma = [double]$g[13]; src = $g[15]; st = $g[16]
            slip = [double]$g[24]; rej = $g[27]; yr = [double]$g[56]; wq = [double]$g[57]
            tr = [double]::NaN
        })
}
function Wrap180([double]$val) { while ($val -gt 180) { $val -= 360 }; while ($val -lt -180) { $val += 360 }; return $val }
function Med($arr) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor(0.5 * ($so.Count - 1))] }
function Pct($arr, [double]$pp) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor($pp * ($so.Count - 1))] }
function Sd($arr) { $nn = @($arr).Count; if ($nn -lt 2) { return 0 }; $mm = ($arr | Measure-Object -Average).Average; $qq = 0.0; foreach ($yy in $arr) { $qq += ($yy - $mm) * ($yy - $mm) }; return [math]::Sqrt($qq / ($nn - 1)) }
function Fmt($xx) { if ([double]::IsNaN($xx)) { return '  n/a' }; return ('{0,5:N1}' -f $xx) }

# --- per-frame travel direction from the POSITIONS ---------------------------
$dLat = 111320.0
for ($i = 0; $i -lt $FRAMES.Count; $i++) {
    $iFrom = [math]::Max(0, $i - 5); $iTo = [math]::Min($FRAMES.Count - 1, $i + 5)
    if ($iFrom -eq $i -or $iTo -eq $i) { continue }
    if (($FRAMES[$iTo].t - $FRAMES[$iFrom].t) -lt 0.7) { continue }
    if ($FRAMES[$i].v -lt 1.0) { continue }
    $mLon = 111320.0 * [math]::Cos($FRAMES[$i].lat * [math]::PI / 180.0)
    $dx = ($FRAMES[$iTo].lon - $FRAMES[$iFrom].lon) * $mLon
    $dy = ($FRAMES[$iTo].lat - $FRAMES[$iFrom].lat) * $dLat
    if ([math]::Sqrt($dx * $dx + $dy * $dy) -lt 1.0) { continue }
    if ([math]::Abs((Wrap180 ($FRAMES[$iTo].cog - $FRAMES[$iFrom].cog))) -gt 8.0) { continue }
    $dd = [math]::Atan2($dx, $dy) * 180.0 / [math]::PI
    if ($dd -lt 0) { $dd += 360 }
    $FRAMES[$i].tr = $dd
}
$withTr = 0
foreach ($fr in $FRAMES) { if (-not [double]::IsNaN($fr.tr)) { $withTr++ } }
Write-Host ("===== {0}" -f (Split-Path $Log -Leaf))
Write-Host ("  frames {0}  |  with position-based travel direction: {1} ({2:N1} %)" -f $FRAMES.Count, $withTr, (100.0 * $withTr / $FRAMES.Count))

# ======================= P1a: rollEnv runs, judged frame-wise ===============
Write-Host ""
Write-Host ("--- P1a  frames rejected as rollEnv (|roll| > {0}): was the HEADING ok? ---" -f $RollEnv)
$runs = New-Object System.Collections.Generic.List[object]
$curRun = $null
foreach ($fr in $FRAMES) {
    if ($fr.rej -eq 'rollEnv') {
        if ($null -eq $curRun) { $curRun = New-Object System.Collections.Generic.List[object]; $runs.Add($curRun) }
        $curRun.Add($fr)
    } else { $curRun = $null }
}
Write-Host ("{0,8} {1,5} {2,7} {3,7} {4,7} {5,7} {6,4} {7,5} {8,5} {9,5} {10,6} {11,6} {12,6} {13,5} {14,-9}" -f `
    't_from', 'n', 'att_spr', 'roll', 'rollSd', 'body_hd', 'hdQ', 'sats', 'fixQ', 'v', 'd_cog', 'd_cog90', 'd_tr', 'n_tr', 'verdict')
$sumN = 0; $nOk = 0; $nBad = 0; $nUnk = 0
foreach ($run in $runs) {
    $sumN += $run.Count
    $attMax = -1e9; $attMin = 1e9
    foreach ($fr in $run) { if ($fr.att -gt $attMax) { $attMax = $fr.att }; if ($fr.att -lt $attMin) { $attMin = $fr.att } }
    $rolls = New-Object System.Collections.Generic.List[double]
    $dcog = New-Object System.Collections.Generic.List[double]
    $dtr = New-Object System.Collections.Generic.List[double]
    $hdqs = New-Object System.Collections.Generic.List[double]
    $satss = New-Object System.Collections.Generic.List[double]
    $fixqs = New-Object System.Collections.Generic.List[double]
    $vs = New-Object System.Collections.Generic.List[double]
    foreach ($fr in $run) {
        $rolls.Add($fr.roll); $hdqs.Add($fr.hdQ); $satss.Add($fr.sats); $fixqs.Add($fr.fixQ); $vs.Add($fr.v)
        if ($fr.v -ge 0.8) { $dcog.Add([math]::Abs((Wrap180 ($fr.att + $Offset - $fr.cog)))) }
        if (-not [double]::IsNaN($fr.tr)) { $dtr.Add([math]::Abs((Wrap180 ($fr.att + $Offset - $fr.tr)))) }
    }
    $mCog = Med $dcog; $mTr = Med $dtr
    $verdict = 'no reference'
    if ((-not [double]::IsNaN($mCog)) -or (-not [double]::IsNaN($mTr))) {
        $worst = 0.0
        if (-not [double]::IsNaN($mCog)) { $worst = $mCog }
        if ((-not [double]::IsNaN($mTr)) -and ($mTr -gt $worst)) { $worst = $mTr }
        if ($worst -le 8.0) { $verdict = 'HEADING OK'; $nOk++ } else { $verdict = 'heading BAD'; $nBad++ }
    } else { $nUnk++ }
    Write-Host ("{0,8:N1} {1,5} {2,7:N1} {3,7:N1} {4,7:N1} {5,7:N1} {6,4} {7,5} {8,5} {9,5:N1} {10} {11} {12} {13,5} {14,-9}" -f `
        $run[0].t, $run.Count, ($attMax - $attMin), (Med $rolls), (Sd $rolls), ($run[0].att + $Offset), `
        (Med $hdqs), (Med $satss), (Med $fixqs), (Med $vs), (Fmt $mCog), (Fmt (Pct $dcog 0.9)), (Fmt $mTr), $dtr.Count, $verdict)
}
Write-Host ("  {0} rollEnv frames in {1} runs  |  HEADING OK: {2} runs  heading BAD: {3} runs  no reference: {4} runs" -f `
    $sumN, $runs.Count, $nOk, $nBad, $nUnk)
Write-Host "  (d_cog = |att+offset - VTG course| at v>=0.8, d_tr = |att+offset - position chord|, per frame)"


# ======================= P1b: wq low -> the model may not invent yaw =======
Write-Host ""
Write-Host ("--- P1b  wq < {0}: what the MODEL invents and what psi does ---------------" -f $WqLow)
$lowFs = New-Object System.Collections.Generic.List[object]
$okFs = New-Object System.Collections.Generic.List[object]
foreach ($fr in $FRAMES) {
    if ($fr.v -lt 1.0) { continue }
    if ($fr.wq -lt $WqLow) { $lowFs.Add($fr) } else { $okFs.Add($fr) }
}
foreach ($grp in @{ label = 'wq < low '; list = $lowFs }, @{ label = 'wq >= low'; list = $okFs }) {
    $ff = $grp.list
    if ($ff.Count -eq 0) { Write-Host ("  {0} no frames" -f $grp.label); continue }
    $errOld = New-Object System.Collections.Generic.List[double]
    $errMeas = New-Object System.Collections.Generic.List[double]
    $errAtt = New-Object System.Collections.Generic.List[double]
    $yrAbs = New-Object System.Collections.Generic.List[double]
    $whl = New-Object System.Collections.Generic.List[double]
    foreach ($fr in $ff) {
        $yrAbs.Add([math]::Abs($fr.yr)); $whl.Add($fr.wheel)
        if ([double]::IsNaN($fr.tr)) { continue }
        $errOld.Add([math]::Abs((Wrap180 ($fr.psi - $fr.tr))))
        # What a yaw=0 filter would follow: the measurement the LOG itself used
        # (src), i.e. the existing validity gates stay in force.
        if ($fr.src -eq 'att') { $meas = $fr.att + $Offset }
        elseif ($fr.src -eq 'cog') { $meas = $fr.cog + $fr.slip }
        else { $meas = [double]::NaN }
        if (-not [double]::IsNaN($meas)) { $errMeas.Add([math]::Abs((Wrap180 ($meas - $fr.tr)))) }
        # For reference: the raw attitude, whether or not it was trusted.
        if ($fr.hdQ -eq 4 -or $fr.hdQ -eq 5) { $errAtt.Add([math]::Abs((Wrap180 ($fr.att + $Offset - $fr.tr)))) }
    }
    $yrMax = 0.0; foreach ($yy in $yrAbs) { if ($yy -gt $yrMax) { $yrMax = $yy } }
    Write-Host ("  {0} frames {1,5}  |yr_model| p50 {2,6:N1} p90 {3,6:N1} max {4,6:N1} deg/s   wheel p50 {5,7:N1} deg" -f `
        $grp.label, $ff.Count, (Med $yrAbs), (Pct $yrAbs 0.9), $yrMax, (Med $whl))
    Write-Host ("               |psi - travel|            p50 {0} p90 {1}   (frames with truth {2})" -f `
        (Fmt (Pct $errOld 0.5)), (Fmt (Pct $errOld 0.9)), $errOld.Count)
    Write-Host ("               |measurement(src) - travel| p50 {0} p90 {1}   (yaw=0 follows this)" -f `
        (Fmt (Pct $errMeas 0.5)), (Fmt (Pct $errMeas 0.9)))
    Write-Host ("               |raw attitude - travel|     p50 {0} p90 {1}   (for reference only)" -f `
        (Fmt (Pct $errAtt 0.5)), (Fmt (Pct $errAtt 0.9)))
}

# --- replay: psi_new with yaw=0 and gain while wq < low ----------------------
$psiSim = $FRAMES[0].psi
$errSim = New-Object System.Collections.Generic.List[double]
$errLog = New-Object System.Collections.Generic.List[double]
$nHold = 0
foreach ($fr in $FRAMES) {
    if ($fr.wq -lt $WqLow) {
        $meas = [double]::NaN
        if ($fr.src -eq 'att') { $meas = $fr.att + $Offset }
        elseif ($fr.src -eq 'cog') { $meas = $fr.cog + $fr.slip }
        if ([double]::IsNaN($meas)) { $nHold++ } else { $psiSim = $psiSim + $Gain * (Wrap180 ($meas - $psiSim)) }
    } else {
        $psiSim = $fr.psi
    }
    if (-not [double]::IsNaN($fr.tr)) {
        $errSim.Add([math]::Abs((Wrap180 ($psiSim - $fr.tr))))
        $errLog.Add([math]::Abs((Wrap180 ($fr.psi - $fr.tr))))
    }
}
Write-Host ""
Write-Host ("  REPLAY (only the wq<{0} phases replaced, gain {1}, source = the LOG's own src, {2} frames held):" -f $WqLow, $Gain, $nHold)
Write-Host ("    |psi - travel|  LOG  p50 {0} p90 {1}   (n={2})" -f (Fmt (Pct $errLog 0.5)), (Fmt (Pct $errLog 0.9)), $errLog.Count)
Write-Host ("    |psi - travel|  SIM  p50 {0} p90 {1}" -f (Fmt (Pct $errSim 0.5)), (Fmt (Pct $errSim 0.9)))

