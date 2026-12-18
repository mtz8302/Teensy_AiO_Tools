param(
    [string]$Filter = '2026-10-01 20-15*',
    [double]$MinM = 20.0,
    [double]$MaxM = 50.0,
    [double]$JumpDeg = 1.5,
    [int]$Top = 15,
    [int]$MaxRows = 90
)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# The CRITICAL SECTION: the operator's report is about a LONG RIGHT CURVE with steady
# speed/roll/heading, and the reception is limited 20...50 m before the WESTERN END of
# the drive. A jump there is what makes the steering "unruhig" - 1...2 deg is enough.
#
# A straight-frame filter CANNOT see this (it IS a curve, the wheel angle is large the
# whole time), so this script judges the CURVE instead:
#   ref[k]     = 5-point median of the raw attitude (removes single-frame artifacts; a
#                steady rotation is NOT removed - same construct as spikes.ps1)
#   jumpAz[k]  = |az_out - ref|          -> what AOG sees that the curve does not have
#   stepAz[k]  = |d az_out| / stepRef   -> the curve moves every frame; a JUMP is stepAz >> stepRef
#   jumpRoll   = |roll_bridge - roll_med5|, stepRoll = |d roll_bridge|
#   jumpPos    = pub_step - v*dt         -> the position jump that reaches AgOpenGPS
#
#   .\critical_section.ps1 -Filter '2026-10-01 20-15*' -MinM 20 -MaxM 50
#   .\critical_section.ps1 -Filter '2026-10-01 20-06*' -MinM 0 -MaxM 110
# ---------------------------------------------------------------------------------
$f = Get-ChildItem -File -Filter "$Filter.txt" | Select-Object -First 1
if ($null -eq $f) { Write-Host "no log matches '$Filter.txt'"; return }
$d = Read-HrLog $f.FullName
$n = $d.n
$hasUni = ($null -ne $d.uni_hdgsd)

# --- along-track distance, measured BACKWARDS from the western end -----------------
function Dist2($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    return [math]::Sqrt($mN * $mN + $mE * $mE)
}
$wIdx = -1; $wLon = 1e9
for ($k = 1; $k -lt $n; $k++) {
    if ($d.qf[$k] -ne 4 -or $d.v_mps[$k] -lt 0.5) { continue }
    if ($d.lon[$k] -lt $wLon) { $wLon = $d.lon[$k]; $wIdx = $k }
}
if ($wIdx -lt 0) { Write-Host 'no RTK-fixed moving frame found'; return }
$dist = New-Object double[] $n
for ($k = 0; $k -lt $n; $k++) { $dist[$k] = [double]::NaN }
# BEFORE the western end: accumulated distance (positive). The west end itself is 0.
$acc = 0.0
for ($k = $wIdx; $k -ge 1; $k--) {
    $acc += (Dist2 $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
    $dist[$k - 1] = $acc
}
$dist[$wIdx] = 0.0
# AFTER it: the same accumulation, stored NEGATIVE (so -MinM/-MaxM can see the recovery).
$acc = 0.0
for ($k = $wIdx + 1; $k -lt $n; $k++) {
    $acc += (Dist2 $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
    $dist[$k] = -$acc
}

# --- 5-point median reference (same construct as spikes.ps1) ----------------------
function Med5v($v, $k) {
    $s = @($v[$k - 2], $v[$k - 1], $v[$k], $v[$k + 1], $v[$k + 2]) | Sort-Object
    return $s[2]
}
$refAtt = New-Object double[] $n; $refRoll = New-Object double[] $n
for ($k = 2; $k -lt $n - 2; $k++) { $refAtt[$k] = Med5v $d.att_hdg_deg $k; $refRoll[$k] = Med5v $d.roll_bridge_deg $k }

$sel = New-Object System.Collections.Generic.List[int]
for ($k = 2; $k -lt $n - 2; $k++) {
    if ([double]::IsNaN($dist[$k])) { continue }
    if ($dist[$k] -ge $MinM -and $dist[$k] -le $MaxM) { $sel.Add($k) }
}
if ($sel.Count -lt 5) { Write-Host "window $MinM...$MaxM m from the western end has only $($sel.Count) frames"; return }

"== {0}" -f $f.Name
"   western end at frame {0} (t={1:N1}s, lat {2:F6} lon {3:F6}); window {4}...{5} m before it = {6} frames ({7:N1}...{8:N1}s)" -f `
    $wIdx, ($d.t[$wIdx] / 1000.0), $d.lat[$wIdx], $d.lon[$wIdx], $MinM, $MaxM, $sel.Count,
    ($d.t[$sel[0]] / 1000.0), ($d.t[$sel[$sel.Count - 1]] / 1000.0)
$qf = @($sel | ForEach-Object { [int]$d.qf[$_] } | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" })
$vv = @($sel | ForEach-Object { $d.v_mps[$_] })
'{0,-8} {1,-26} {2,-30} {3}' -f 'quality', ('qf ' + ($qf -join ' ')),
    ('uni_hdgsd p50 ' + [math]::Round((Pct @($sel | ForEach-Object { $d.uni_hdgsd[$_] }) 0.5), 2) + ' max ' + [math]::Round(((@($sel | ForEach-Object { $d.uni_hdgsd[$_] })) | Measure-Object -Maximum).Maximum, 1)),
    ('v p50 ' + [math]::Round((Pct $vv 0.5), 2) + ' ... ' + [math]::Round((($vv) | Measure-Object -Maximum).Maximum, 2) + ' m/s')
if ($hasUni) {
    $bl = @($sel | ForEach-Object { $d.baseline_m[$_] })
    $bd = @($sel | ForEach-Object { $d.baseline_dev_pct[$_] })
    'baseline  p1 {0:N3} p50 {1:N3} p99 {2:N3} m   |dev| p50 {3:N2} p99 {4:N2} max {5:N2} %' -f `
        (Pct $bl 0.01), (Pct $bl 0.5), (Pct $bl 0.99), (Pct @($bd | ForEach-Object { [math]::Abs($_) }) 0.5),
        (Pct @($bd | ForEach-Object { [math]::Abs($_) }) 0.99), ((@($bd | ForEach-Object { [math]::Abs($_) })) | Measure-Object -Maximum).Maximum
}

# --- RECEPTION QUALITY inside the window -----------------------------------------
function Hist($a) { (($a | Group-Object | Sort-Object { [double]$_.Name } | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ') }
function MaxOf($a) { ($a | Measure-Object -Maximum).Maximum }
''
'RECEPTION QUALITY in the window:'
$sat = @($sel | ForEach-Object { $d.sats[$_] })
$hop = @($sel | ForEach-Object { $d.hdop[$_] })
$gsd = @($sel | ForEach-Object { $d.uni_hdgsd[$_] })
$psd = @($sel | ForEach-Object { $d.uni_ptchsd[$_] })
$uln = @($sel | ForEach-Object { $d.uni_len[$_] })
$bmm = @($sel | ForEach-Object { $d.baseline_m[$_] })
$bdd = @($sel | ForEach-Object { [math]::Abs($d.baseline_dev_pct[$_]) })
$pa  = @($sel | ForEach-Object { $d.pos_age_ms[$_] })
'{0,-22} {1}' -f 'headingQuality (qf)',  (Hist (@($sel | ForEach-Object { [int]$d.qf[$_] })))
'{0,-22} {1}' -f 'pos fixQuality (fQ)',  (Hist (@($sel | ForEach-Object { [int]$d.fixQ[$_] })))
'{0,-22} {1}' -f 'source (src)',         ((@($sel | ForEach-Object { $d.str.src[$_] }) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
'{0,-22} {1}' -f 'reject reason (rej)',  ((@($sel | ForEach-Object { $d.str.rej[$_] }) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
'{0,-22} {1}' -f 'roll source',          (Hist (@($sel | ForEach-Object { [int]$d.roll_src[$_] })))
'{0,-22} {1}' -f 'pfb / publim',         ((Hist (@($sel | ForEach-Object { [int]$d.pfb[$_] }))) + '  /  ' + (Hist (@($sel | ForEach-Object { [int]$d.publim[$_] }))))
'{0,-22} {1}' -f 'sats      p1/p50/max', ('{0:N0} {1:N0} {2:N0}' -f (Pct $sat 0.01), (Pct $sat 0.5), (MaxOf $sat))
'{0,-22} {1}' -f 'hdop      p50/p90/max', ('{0:N2} {1:N2} {2:N2}' -f (Pct $hop 0.5), (Pct $hop 0.9), (MaxOf $hop))
'{0,-22} {1}' -f 'hdgstddev p50/max',    ('{0:N2} {1:N1}' -f (Pct $gsd 0.5), (MaxOf $gsd))
'{0,-22} {1}' -f 'ptchstddv p50/max',    ('{0:N2} {1:N1}' -f (Pct $psd 0.5), (MaxOf $psd))
'{0,-22} {1}' -f 'uni length p1/p50/p99',('{0:N3} {1:N3} {2:N3}' -f (Pct $uln 0.01), (Pct $uln 0.5), (Pct $uln 0.99))
'{0,-22} {1}' -f 'baseline  p1/p50/p99', ('{0:N3} {1:N3} {2:N3}' -f (Pct $bmm 0.01), (Pct $bmm 0.5), (Pct $bmm 0.99))
'{0,-22} {1}' -f '|base dev|% p50/max',  ('{0:N2} {1:N2}' -f (Pct $bdd 0.5), (MaxOf $bdd))
'{0,-22} {1}' -f 'pos age ms p50/max',   ('{0:N0} {1:N0}' -f (Pct $pa 0.5), (MaxOf $pa))
''
"reception quality per frame in the window (capped at $MaxRows rows):"
'     t   dist     v  hq fQ sat hdop |  hdgSD  pchSD  u_len   base   dev% | src     rej     pfb publim    dRx |     att      psi   dPsi    dAz |   az_out   yr   roll_b dRoll rsrc'
$stepN = [math]::Max(1, [int][math]::Ceiling($sel.Count / [double]$MaxRows))
for ($i = 0; $i -lt $sel.Count; $i += $stepN) {
    $k = $sel[$i]
    $dRx = (Dist2 $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
    '{0,7:N1} {1,6:N1} {2,5:N2} {3,3} {4,2} {5,3} {6,4:N1} | {7,6:N2} {8,6:N2} {9,6:N3} {10,6:N3} {11,6:N2} | {12,-6} {13,-7} {14,3} {15,6} {16,6:N3} | {17,6:N1} {18,9:N1} {19,7:N2} {20,6:N2} | {21,9:N1} {22,5:N1} {23,7:N2} {24,6:N2} {25,4}' -f `
        ($d.t[$k] / 1000.0), $dist[$k], $d.v_mps[$k], $d.qf[$k], $d.fixQ[$k], $d.sats[$k], $d.hdop[$k],
        $d.uni_hdgsd[$k], $d.uni_ptchsd[$k], $d.uni_len[$k], $d.baseline_m[$k], $d.baseline_dev_pct[$k],
        $d.str.src[$k], $d.str.rej[$k], [int]$d.pfb[$k], [int]$d.publim[$k], $dRx,
        $d.att_hdg_deg[$k], $d.psi_deg[$k], (Wrap180 ($d.psi_deg[$k] - $d.psi_deg[$k - 1])),
        (Wrap180 ($d.az_out[$k] - $d.az_out[$k - 1])),
        $d.az_out[$k], $d.yr[$k], $d.roll_bridge_deg[$k], ($d.roll_bridge_deg[$k] - $d.roll_bridge_deg[$k - 1]), [int]$d.roll_src[$k]
}
''
'dRx = the RECEIVER`s own position step from its lat/lon. A frozen dRx with publim=0 while v > 0'
'means AgOpenGPS received a STANDING position - the catch-up when the fix returns is the position'
'jump the operator reports. hdgSD/pchSD = the receiver`s own UNIHEADINGA standard deviations,'
'u_len/base = the solved baseline length (0 = no baseline solution at all).'

# --- jump statistics inside the window ------------------------------------------
$jAz = @(); $sAz = @(); $sRef = @(); $jRoll = @(); $sRoll = @(); $jPos = @()
foreach ($k in $sel) {
    $jAz += [math]::Abs((Wrap180 ($d.az_out[$k] - $refAtt[$k])))
    $sAz += [math]::Abs((Wrap180 ($d.az_out[$k] - $d.az_out[$k - 1])))
    $sRef += [math]::Abs((Wrap180 ($refAtt[$k] - $refAtt[$k - 1])))
    $jRoll += [math]::Abs((Wrap180 ($d.roll_bridge_deg[$k] - $refRoll[$k])))
    $sRoll += [math]::Abs($d.roll_bridge_deg[$k] - $d.roll_bridge_deg[$k - 1])
    $exp = $d.v_mps[$k] * (($d.t[$k] - $d.t[$k - 1]) / 1000.0)
    $jPos += ([math]::Abs($d.pub_step[$k]) - $exp)
}
''
'JUMP measure inside the window (n={0} frames):' -f $sel.Count
'{0,-28} {1,7} {2,7} {3,7} {4,7} {5,9}' -f 'measure','p50','p90','p99','max','count>thr'
$tbl = @(
    @{ n = 'az_out vs 5-med att   '; a = $jAz;   thr = $JumpDeg },
    @{ n = 'az_out step per frame '; a = $sAz;   thr = $JumpDeg },
    @{ n = 'att step per frame   '; a = $sRef;  thr = $JumpDeg },
    @{ n = 'roll_bridge vs 5-med '; a = $jRoll; thr = 0.75 },
    @{ n = 'roll step per frame  '; a = $sRoll; thr = 0.75 },
    @{ n = 'pub pos step - v*dt  '; a = $jPos;  thr = 0.10 }
)
foreach ($r in $tbl) {
    $nn = @($r.a | Where-Object { $_ -gt $r.thr }).Count
    '{0,-28} {1,7:N2} {2,7:N2} {3,7:N2} {4,7:N2} {5,9}' -f $r.n, (Pct $r.a 0.5), (Pct $r.a 0.9), (Pct $r.a 0.99), (($r.a | Measure-Object -Maximum).Maximum), $nn
}
''
'rejections in window: ' + ((@($sel | ForEach-Object { $d.str.rej[$_] }) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
'sources    in window: ' + ((@($sel | ForEach-Object { $d.str.src[$_] }) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
'roll_src   in window: ' + ((@($sel | ForEach-Object { [int]$d.roll_src[$_] }) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' ')
'roll range in window: {0:N1} ... {1:N1} deg' -f (($sel | ForEach-Object { $d.roll_bridge_deg[$_] }) | Measure-Object -Minimum).Minimum, (($sel | ForEach-Object { $d.roll_bridge_deg[$_] }) | Measure-Object -Maximum).Maximum

$worst = @($sel | Sort-Object { -[math]::Abs((Wrap180 ($d.az_out[$_] - $refAtt[$_]))) } | Select-Object -First $Top)
''
"worst $Top heading frames of the window (dist = m relative to the western end, + = before it):"
'     t   dist     v  hq fQ  hdgsd  src   rej    pfb publim    dRx |     att   az_out     dAz    dRef |  roll_b  dRoll rsrc'
foreach ($k in $worst) {
    $dRx = (Dist2 $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
    '{0,7:N1} {1,6:N1} {2,5:N2} {3,3} {4,2} {5,7:N2} {6,-6} {7,-7} {8,3} {9,6} {10,6:N3} | {11,7:N2} {12,8:N2} {13,7:N2} {14,7:N2} | {15,7:N2} {16,6:N2} {17,4}' -f `
        ($d.t[$k] / 1000.0), $dist[$k], $d.v_mps[$k], $d.qf[$k], $d.fixQ[$k], $d.uni_hdgsd[$k], $d.str.src[$k], $d.str.rej[$k],
        [int]$d.pfb[$k], [int]$d.publim[$k], $dRx,
        $d.att_hdg_deg[$k], $d.az_out[$k], (Wrap180 ($d.az_out[$k] - $d.az_out[$k - 1])), (Wrap180 ($refAtt[$k] - $refAtt[$k - 1])),
        $d.roll_bridge_deg[$k], ($d.roll_bridge_deg[$k] - $d.roll_bridge_deg[$k - 1]), [int]$d.roll_src[$k]
}
''
'pfb = position fall-back active, publim = the published position is the projection, dRx = the'
'RECEIVER own position step from its lat/lon (the bridge does not log posStepRawM on a qf=0 fix).'
'A frozen dRx with publim=0 means AgOpenGPS received a STANDING position while driving - the'
'catch-up when the fix returns is the position jump the operator reports.'
