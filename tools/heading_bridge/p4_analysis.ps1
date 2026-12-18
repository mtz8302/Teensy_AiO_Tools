param([string]$Log, [double]$Offset = 90.0, [double]$BadTruth = 15.0, [double]$Win = 1.0)
# ============================================================================
# Analyses for the operator questions of 2026-09-30:
#   4.2 how long would AOG be blind if we published no heading until one exists?
#   4.3 how good is the VTG course (COG) as a heading, per SPEED - i.e. how many
#       jitter events (> 1/3/5 deg per 100 ms) does the COG cause below 2 m/s?
#   4.4 how good is the existing bad-heading HEURISTIC? Confusion matrix against
#       the position-derived travel direction as the independent truth.
# NOTE PowerShell: variable names are case-insensitive - $FRAMES (list) and $fr
# (loop variable) must differ, as must $Gain-like params and loop counters.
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
            psi = [double]$g[12]; sig = [double]$g[13]; src = $g[15]; st = $g[16]
            rej = $g[27]; wq = [double]$g[57]; yr = [double]$g[56]
            tr = [double]::NaN; dpsi = 0.0
        })
}
function Wrap180([double]$val) { while ($val -gt 180) { $val -= 360 }; while ($val -lt -180) { $val += 360 }; return $val }
function Med($arr) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor(0.5 * ($so.Count - 1))] }
function Pct($arr, [double]$pp) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor($pp * ($so.Count - 1))] }
function Fmt($xx) { if ([double]::IsNaN($xx)) { return '  n/a' }; return ('{0,6:N1}' -f $xx) }

$dLat = 111320.0
for ($i = 0; $i -lt $FRAMES.Count; $i++) {
    if ($i -gt 0) { $FRAMES[$i].dpsi = [math]::Abs((Wrap180 ($FRAMES[$i].psi - $FRAMES[$i - 1].psi))) }
    $iFrom = [math]::Max(0, $i - 10); $iTo = [math]::Min($FRAMES.Count - 1, $i + 10)
    if ($iFrom -eq $i -or $iTo -eq $i) { continue }
    if (($FRAMES[$iTo].t - $FRAMES[$iFrom].t) -lt ($Win * 0.8)) { continue }
    if ($FRAMES[$i].v -lt 0.4) { continue }
    $mLon = 111320.0 * [math]::Cos($FRAMES[$i].lat * [math]::PI / 180.0)
    $dx = ($FRAMES[$iTo].lon - $FRAMES[$iFrom].lon) * $mLon
    $dy = ($FRAMES[$iTo].lat - $FRAMES[$iFrom].lat) * $dLat
    if ([math]::Sqrt($dx * $dx + $dy * $dy) -lt 0.5) { continue }
    $dd = [math]::Atan2($dx, $dy) * 180.0 / [math]::PI
    if ($dd -lt 0) { $dd += 360 }
    $FRAMES[$i].tr = $dd
}
$withTr = 0
foreach ($fr in $FRAMES) { if (-not [double]::IsNaN($fr.tr)) { $withTr++ } }
Write-Host ("===== {0}" -f (Split-Path $Log -Leaf))
Write-Host ("  frames {0}   position-derived travel direction available: {1} ({2:N1} %)" -f $FRAMES.Count, $withTr, (100.0 * $withTr / $FRAMES.Count))

# ======================= 4.2 blind phases ===================================
Write-Host ""
Write-Host "--- 4.2  phases from start (t=0 = log start) ------------------------------"
$noFixEnd = 0.0; $badHprEnd = 0.0; $srcOk = 0.0
foreach ($fr in $FRAMES) {
    if ($fr.fixQ -le 0) { $noFixEnd = $fr.t }
    elseif ($fr.hdQ -lt 3) { $badHprEnd = $fr.t }
}
$moving = 0; $mv = 0.0; $firstSrc = 0.0
foreach ($fr in $FRAMES) {
    if ($fr.v -ge 1.5) { $moving++; if ($mv -eq 0.0) { $mv = $fr.t } }
    if ($firstSrc -eq 0.0 -and ($fr.src -eq 'cog' -or $fr.src -eq 'path')) { $firstSrc = $fr.t }
}
Write-Host ("  last frame with fixQ<=0: t={0,6:N1}s   last frame with HPR QF<3: t={1,6:N1}s" -f $noFixEnd, $badHprEnd)
Write-Host ("  first frame with v>=1.5 m/s: t={0,6:N1}s ({1} frames)   first movement-based heading (src=cog/path): t={2,6:N1}s" -f $mv, $moving, $firstSrc)
Write-Host ("  -> a PAOGI that requires its OWN heading would be silent until t={0:N1}s in this log" -f ([math]::Max($badHprEnd, $firstSrc)))

# ======================= 4.3 COG quality per speed ==========================
Write-Host ""
Write-Host "--- 4.3  VTG course (COG) quality and the jitter it causes, per speed ------"
Write-Host ("{0,10} {1,6} {2,10} {3,8} {4,8} {5,8} {6,8} {7,7} {8,7}" -f 'v_bin', 'n', 'dCOG-tr', 'p90', 'n_dPSI', '>1deg', '>3deg', '>5deg', 'src=cog')
$bins = @(@{ lo = 0.3; hi = 1.0 }, @{ lo = 1.0; hi = 1.5 }, @{ lo = 1.5; hi = 2.0 },
          @{ lo = 2.0; hi = 3.0 }, @{ lo = 3.0; hi = 5.0 }, @{ lo = 5.0; hi = 99.0 })
foreach ($bn in $bins) {
    $sel = New-Object System.Collections.Generic.List[object]
    foreach ($fr in $FRAMES) { if ($fr.v -ge $bn.lo -and $fr.v -lt $bn.hi) { $sel.Add($fr) } }
    if ($sel.Count -eq 0) { Write-Host ("{0,4:N1}...{1,-4:N1}      no frames" -f $bn.lo, $bn.hi); continue }
    $dev = New-Object System.Collections.Generic.List[double]
    $ste1 = 0; $ste3 = 0; $ste5 = 0; $nCog = 0; $nStep = 0
    foreach ($fr in $sel) {
        if (-not [double]::IsNaN($fr.tr)) { $dev.Add([math]::Abs((Wrap180 ($fr.cog - $fr.tr)))) }
        if ($fr.dpsi -gt 0.0) { $nStep++ }
        if ($fr.dpsi -gt 1.0) { $ste1++ }
        if ($fr.dpsi -gt 3.0) { $ste3++ }
        if ($fr.dpsi -gt 5.0) { $ste5++ }
        if ($fr.src -eq 'cog') { $nCog++ }
    }
    Write-Host ("{0,4:N1}...{1,-4:N1} {2,6} {3,10} {4,8} {5,8} {6,8} {7,8} {8,7:N1} {9,7:N0}" -f `
        $bn.lo, $bn.hi, $sel.Count, (Fmt (Med $dev)), (Fmt (Pct $dev 0.9)), $nStep, $ste1, $ste3, $ste5, (100.0 * $nCog / $sel.Count))
}

# ======================= 4.4 heuristic quality ==============================
# Truth: the direction of travel from the POSITIONS (independent of any firmware
# belief). A frame whose raw attitude heading (att + offset) is further than
# BadTruthDeg away from it is BAD. Only frames with a truth can be judged, i.e.
# moving and straight - which is also where accepting a bad heading hurts.
Write-Host ""
Write-Host ("--- 4.4  bad-heading heuristic vs the position truth (> {0} deg = BAD) ------" -f $BadTruth)
$tp = 0; $fp = 0; $tn = 0; $fn = 0
$reasons = @{}
$fnList = New-Object System.Collections.Generic.List[object]
foreach ($fr in $FRAMES) {
    if ([double]::IsNaN($fr.tr)) { continue }
    # The HPR is only a candidate measurement when the receiver claims one; a
    # zeroed/invalid sentence is BAD by definition (nothing to measure).
    $rawBad = ($fr.hdQ -lt 3) -or ([math]::Abs((Wrap180 ($fr.att + $Offset - $fr.tr))) -gt $BadTruth)
    $rejected = ($fr.rej -ne 'none')
    if ($rawBad) {
        if ($rejected) {
            $tp++
            if ($reasons.ContainsKey($fr.rej)) { $reasons[$fr.rej]++ } else { $reasons[$fr.rej] = 1 }
        } else {
            $fn++
            $fnList.Add($fr)
        }
    } else {
        if ($rejected) { $fp++ } else { $tn++ }
    }
}
$tot = $tp + $fp + $tn + $fn
$sens = if (($tp + $fn) -gt 0) { 100.0 * $tp / ($tp + $fn) } else { 0 }
$spec = if (($tn + $fp) -gt 0) { 100.0 * $tn / ($tn + $fp) } else { 0 }
$prec = if (($tp + $fp) -gt 0) { 100.0 * $tp / ($tp + $fp) } else { 0 }
Write-Host ("  judged frames {0}:  BAD {1}  good {2}" -f $tot, ($tp + $fn), ($tn + $fp))
Write-Host ("  bad heading REJECTED (sensitivity) {0:N1} %   good heading KEPT {1:N1} % (specificity)" -f $sens, $spec)
Write-Host ("  a rejection was justified in {0:N1} % of the cases (precision)" -f $prec)
Write-Host ("  reasons for catching a bad one: " + (($reasons.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0}={1}' -f $_.Key, $_.Value }) -join '  '))
if ($fn -gt 0) {
    $dl = New-Object System.Collections.Generic.List[double]
    foreach ($fr in $fnList) { $dl.Add([math]::Abs((Wrap180 ($fr.att + $Offset - $fr.tr)))) }
    Write-Host ("  MISSED (accepted although BAD) {0} frames: |att+offset-travel| p50 {1} p90 {2} deg" -f `
        $fn, (Fmt (Med $dl)), (Fmt (Pct $dl 0.9)))
    Write-Host ("    their apparent state: " + (($fnList | Group-Object st | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join '  ') +
                "   qf: " + (($fnList | Group-Object hdQ | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join ' ') +
                "   reject-tag: " + (($fnList | Group-Object rej | ForEach-Object { '{0}={1}' -f $_.Name, $_.Count }) -join ' '))
}
# How much did the misses actually move psi? (the honest impact measure)
if ($fn -gt 0) {
    $sel = New-Object System.Collections.Generic.List[object]
    foreach ($fr in $fnList) { if ($fr.v -ge 1.0 -and $fr.src -eq 'att') { $sel.Add($fr) } }
    Write-Host ("    of those, {0} actually DROVE psi (src=att at v>=1 m/s) - only these are real damage" -f $sel.Count)
}

