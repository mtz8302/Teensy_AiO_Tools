param([string]$Log, [double]$Offset = 90.0, [double]$MinV = 1.0)
# ============================================================================
# WARNING (2026-09-30): the class table below counts |d psi| per 100 ms, which
# CANNOT tell jitter from a real turn - the burst it flags in the tree log
# (t=83...85 s) is a real ~100 deg turn (verified: the position chord turns by
# -24...-48 deg/s there). Use jitter_path_ref.ps1 for the jitter question.
# Keep THIS tool for section C: the per-frame gain/innov/mdev/mgate of the frames
# that moved psi, plus the truth columns that separate a turn from a burst.
#
# "Did any of the implemented measures reduce the jitter under the trees?"
# Attribution + counterfactual, offline, no new drive needed.
#
#  A  attribute every 100 ms heading step |d psi| to its cause:
#     measurement moved (|d att| >= 1 deg)  vs  filter-only, and
#     wq < 30 (P1b touches it) vs wq >= 30 (untouched), and the source.
#  B  replay psi from the log's OWN columns (yr = the model rate,
#     innov/gain = the applied measurement update) and validate it against the
#     logged psi - only then is a counterfactual believable.
#  C  replay with a per-step gain cap (CapDeg per 100 ms) -> jitter vs
#     tracking error against the position truth.
#
# Columns (0-based after "HR,"): 4 v, 5 cog, 6 att, 8 hdQ, 12 psi, 15 src,
# 27 rej, 56 yr, 57 wq, 60 innov, 61 gain, 62 meas
# ============================================================================
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$L = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; cog = [double]$g[5]; att = [double]$g[6]; hdQ = [int]$g[8]
            psi = [double]$g[12]; src = $g[15]; rej = $g[27]; yr = [double]$g[56]
            wq = [double]$g[57]; innov = 0.0; gain = 0.0; meas = -1
            mdev = [double]$g[54]; mgate = [int]$g[55]; sats = [int]$g[9]
            dpsi = 0.0; datt = 0.0; tr = [double]::NaN
        })
}
# columns 60...62 exist since 2026-09-29
$idx = 0
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 63) { continue }
    if ($idx -lt $ROWS.Count) {
        $ROWS[$idx].innov = [double]$g[60]
        $ROWS[$idx].gain = [double]$g[61]
        $ROWS[$idx].meas = [int]$g[62]
    }
    $idx++
}
function Wrap180([double]$val) { while ($val -gt 180) { $val -= 360 }; while ($val -lt -180) { $val += 360 }; return $val }
function Med($arr) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor(0.5 * ($so.Count - 1))] }
function Pct($arr, [double]$pp) { $so = @($arr | Sort-Object); if ($so.Count -eq 0) { return [double]::NaN }; return [double]$so[[int][math]::Floor($pp * ($so.Count - 1))] }
function Fmt($xx) { if ([double]::IsNaN($xx)) { return '  n/a' }; return ('{0,6:N2}' -f $xx) }
$dLat = 111320.0
for ($i = 0; $i -lt $ROWS.Count; $i++) {
    if ($i -gt 0) {
        $ROWS[$i].dpsi = [math]::Abs((Wrap180 ($ROWS[$i].psi - $ROWS[$i - 1].psi)))
        $ROWS[$i].datt = [math]::Abs((Wrap180 ($ROWS[$i].att - $ROWS[$i - 1].att)))
    }
    $iFrom = [math]::Max(0, $i - 10); $iTo = [math]::Min($ROWS.Count - 1, $i + 10)
    if ($iFrom -eq $i -or $iTo -eq $i) { continue }
    if (($ROWS[$iTo].t - $ROWS[$iFrom].t) -lt 0.8) { continue }
    if ($ROWS[$i].v -lt 0.4) { continue }
    $mLon = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
    $dx = ($ROWS[$iTo].lon - $ROWS[$iFrom].lon) * $mLon
    $dy = ($ROWS[$iTo].lat - $ROWS[$iFrom].lat) * $dLat
    if ([math]::Sqrt($dx * $dx + $dy * $dy) -lt 0.5) { continue }
    if ([math]::Abs((Wrap180 ($ROWS[$iTo].cog - $ROWS[$iFrom].cog))) -gt 8.0) { continue }
    $dd = [math]::Atan2($dx, $dy) * 180.0 / [math]::PI
    if ($dd -lt 0) { $dd += 360 }
    $ROWS[$i].tr = $dd
}
Write-Host ("===== {0}   {1} frames" -f (Split-Path $Log -Leaf), $ROWS.Count)

# ======================= A  attribution =====================================
Write-Host ""
Write-Host "--- A  who moved psi? (per 100 ms step, v >= $MinV m/s) --------------------"
Write-Host ("{0,-34} {1,6} {2,8} {3,7} {4,7} {5,7} {6,8} {7,8}" -f 'class', 'n', 'med|dpsi|', '>1deg', '>3deg', '>5deg', 'gain_p90', 'innov_p90')
$classes = @(
    @{ name = 'att, wq>=30, measurement moved'; ok = { param($r) $r.src -eq 'att' -and $r.wq -ge 30 -and $r.datt -ge 1.0 } },
    @{ name = 'att, wq>=30, filter-only    '; ok = { param($r) $r.src -eq 'att' -and $r.wq -ge 30 -and $r.datt -lt 1.0 } },
    @{ name = 'att, wq<30 (P1b target)    '; ok = { param($r) $r.src -eq 'att' -and $r.wq -lt 30 } },
    @{ name = 'cog/path, v<2 (4.3 target) '; ok = { param($r) ($r.src -eq 'cog' -or $r.src -eq 'path') -and $r.v -lt 2.0 } },
    @{ name = 'cog/path, v>=2             '; ok = { param($r) ($r.src -eq 'cog' -or $r.src -eq 'path') -and $r.v -ge 2.0 } },
    @{ name = 'deadreck (hold)            '; ok = { param($r) $r.src -eq 'deadreck' } }
)
foreach ($cl in $classes) {
    $sel = New-Object System.Collections.Generic.List[object]
    foreach ($row in $ROWS) {
        if ($row.v -lt $MinV -or $row.dpsi -le 0.0) { continue }
        if (& $cl.ok $row) { $sel.Add($row) }
    }
    if ($sel.Count -eq 0) { Write-Host ("{0}   no frames" -f $cl.name); continue }
    $dp = New-Object System.Collections.Generic.List[double]
    $ga = New-Object System.Collections.Generic.List[double]
    $in = New-Object System.Collections.Generic.List[double]
    $s1 = 0; $s3 = 0; $s5 = 0
    foreach ($row in $sel) {
        $dp.Add($row.dpsi); $ga.Add($row.gain); $in.Add([math]::Abs($row.innov))
        if ($row.dpsi -gt 1.0) { $s1++ }
        if ($row.dpsi -gt 3.0) { $s3++ }
        if ($row.dpsi -gt 5.0) { $s5++ }
    }
    Write-Host ("{0} {1,6} {2,8} {3,7} {4,7} {5,7} {6,8} {7,8}" -f `
        $cl.name, $sel.Count, (Fmt (Med $dp)), $s1, $s3, $s5, (Fmt (Pct $ga 0.9)), (Fmt (Pct $in 0.9)))
}

# ======================= C  the class that owns the trees jitter ============
# NOT a full KF replay: the log samples at 10 Hz while the COG measurement runs at
# 100 Hz, so the printed innov/gain are only the LAST update of each frame - a
# replay cannot be validated from the log. What IS valid: the per-frame numbers of
# exactly the frames that moved psi, and whether the model gate was holding R up.
Write-Host ""
Write-Host "--- C  the worst class in detail (att, wq>=30, measurement moved, |dpsi| > 3) ---"
Write-Host "    att_tr / psi_tr: deviation from the POSITION chord (+-1 s). Both small = a REAL"
Write-Host "    turn; att_tr large while the chord is calm = the receiver's heading jittered."
Write-Host ("{0,7} {1,6} {2,5} {3,7} {4,8} {5,7} {6,8} {7,6} {8,6} {9,7} {10,7} {11,5}" -f 't_s', 'v', 'wq', 'd_att', 'innov', 'gain', 'mdev', 'mgate', 'rej', 'att_tr', 'psi_tr', 'hdQ')
$mvs = New-Object System.Collections.Generic.List[object]
$gateOn = 0; $gateTot = 0
foreach ($row in $ROWS) {
    if ($row.v -lt $MinV -or $row.dpsi -le 1.0) { continue }
    if (-not ($row.src -eq 'att' -and $row.wq -ge 30 -and $row.datt -ge 1.0)) { continue }
    $gateTot++
    $gateOn += $row.mgate
    if ($row.dpsi -gt 3.0) { $mvs.Add($row) }
}
foreach ($row in ($mvs | Sort-Object -Property dpsi -Descending | Select-Object -First 20)) {
    $attTr = [double]::NaN; $psiTr = [double]::NaN
    if (-not [double]::IsNaN($row.tr)) {
        $attTr = [math]::Abs((Wrap180 ($row.att + $Offset - $row.tr)))
        $psiTr = [math]::Abs((Wrap180 ($row.psi - $row.tr)))
    }
    Write-Host ("{0,7:N1} {1,6:N2} {2,5:N0} {3,7:N1} {4,8:N2} {5,7:N2} {6,8:N1} {7,6} {8,6} {9,7} {10,7} {11,5}" -f `
        $row.t, $row.v, $row.wq, $row.datt, $row.innov, $row.gain, $row.mdev, $row.mgate, $row.rej, (Fmt $attTr), (Fmt $psiTr), $row.hdQ)
}
Write-Host ("  of {0} frames in this class the model gate held R up in {1} ({2:N1} %)   frames > 3 deg: {3}" -f `
    $gateTot, $gateOn, (100.0 * $gateOn / [math]::Max(1, $gateTot)), $mvs.Count)
$jm = New-Object System.Collections.Generic.List[double]
$jg = New-Object System.Collections.Generic.List[double]
$ji = New-Object System.Collections.Generic.List[double]
foreach ($row in $mvs) { $jm.Add($row.mdev); $jg.Add($row.gain); $ji.Add([math]::Abs($row.innov)) }
Write-Host ("  of those: mdev p50 {0}  gain p50 {1}  |innov| p50 {2}  -> the gate's floor was not reached" -f `
    (Fmt (Med $jm)), (Fmt (Med $jg)), (Fmt (Med $ji)))

