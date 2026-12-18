param([string]$Filter = '2026-10-04*', [double]$MinV = 1.5, [double]$MaxWheel = 5.0,
      [double]$MaxTurn = 2.0, [int]$BinS = 20)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# WHERE AND WHEN IS THE SKEW BORN?   (operator 2026-10-04: "faehrt noch recht oft schraeg")
# ---------------------------------------------------------------------------------
# askew.ps1 measures the TOTAL (travel - az_out). This script asks WHERE it comes from and
# WHEN it appears, on ULTRA straight + fully RTK-fixed frames only (the same gate askew
# uses: v >= MinV, not reversing, |wheel| <= MaxWheel, 11 consecutive frames qf = fixQ = 4
# and the turn rate over that 1 s window below MaxTurn deg):
#
#   travel-psi     the skew AgOpenGPS steers away from, because az_out = psi - offset
#   travel-att     the mounting offset AOG has to carry - it must be a CONSTANT (~+88.3)
#   travel-az_out  what askew prints (the sum the operator sees)
#   psi_att        the firmware's OWN pass-through check: psi - (att + offset). It must stay
#                  near 0, because psi is fed by the attitude whenever a frame is accepted.
#   innov / gain   if psi_att is large although the frames are clean, these two say why the
#                  attitude measurement did not move psi (innovation gate / Kalman gain).
#
# Reading it:
#   psi_att ~ 0 on clean frames, large in between -> the error is BORN while the attitude is
#       missing (trees) and the fall-back cannot remove it        => MEASUREMENT problem
#   psi_att large on the clean frames too                        => FILTER / weighting
#   travel-att not constant                                      => receiver / offset path
#
# The trend table (skew, psi_att, LIVE share, |roll|) shows WHEN, and whether it tracks the
# roll or the reception gaps.
# =================================================================================

$mm = 111320.0

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null
    try { $d = Read-HrLog $f.FullName } catch { Write-Host ("[skip] " + $f.Name); continue }
    if ($null -eq $d -or $d.n -lt 200) { continue }
    $n = $d.n
    $t0 = $d.t_ms[0]
    $nBins = [int][math]::Floor((($d.t_ms[$n - 1] - $t0) / 1000.0) / $BinS) + 1
    $bSk = @(); $bPa = @(); $bRo = @()
    for ($q = 0; $q -lt $nBins; $q++) {
        $bSk += ,(New-Object System.Collections.Generic.List[double])
        $bPa += ,(New-Object System.Collections.Generic.List[double])
        $bRo += ,(New-Object System.Collections.Generic.List[double])
    }
    $bLive = @(0) * $nBins
    $bAll = @(0) * $nBins
    for ($k = 0; $k -lt $n; $k++) {
        $bi = [int][math]::Floor((($d.t_ms[$k] - $t0) / 1000.0) / $BinS)
        if ($bi -lt 0) { $bi = 0 }
        if ($bi -ge $nBins) { $bi = $nBins - 1 }
        $bAll[$bi] = $bAll[$bi] + 1
        if ([string]$d.str.state[$k] -eq 'LIVE') { $bLive[$bi] = $bLive[$bi] + 1 }
    }

    $sk = New-Object System.Collections.Generic.List[double]
    $skA = New-Object System.Collections.Generic.List[double]
    $skZ = New-Object System.Collections.Generic.List[double]
    $pa = New-Object System.Collections.Generic.List[double]
    $ino = New-Object System.Collections.Generic.List[double]
    $gan = New-Object System.Collections.Generic.List[double]
    $rol = New-Object System.Collections.Generic.List[double]
    $sLo = New-Object System.Collections.Generic.List[double]
    $sHi = New-Object System.Collections.Generic.List[double]
    $pLo = New-Object System.Collections.Generic.List[double]
    $pHi = New-Object System.Collections.Generic.List[double]
    $yrl = New-Object System.Collections.Generic.List[double]
    $wql = New-Object System.Collections.Generic.List[double]
    $rbl = New-Object System.Collections.Generic.List[double]
    $sYrLo = New-Object System.Collections.Generic.List[double]
    $sYrHi = New-Object System.Collections.Generic.List[double]
    $rows = New-Object System.Collections.Generic.List[object]
    $rla = New-Object System.Collections.Generic.List[double]
    $rlp = New-Object System.Collections.Generic.List[double]
    $nClip = 0
    $nFree = 0
    $skClip = New-Object System.Collections.Generic.List[double]
    $skFree = New-Object System.Collections.Generic.List[double]
    $srcClean = @{}
    $stateClean = @{}
    $azFirst = [double]::NaN; $azLast = [double]::NaN
    for ($k = 10; $k -lt $n; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if ($d.rev[$k] -ne 0) { continue }
        if ([math]::Abs($d.wheel_deg[$k]) -gt $MaxWheel) { continue }
        $okf = $true
        for ($q = $k - 10; $q -le $k; $q++) { if ($d.qf[$q] -ne 4 -or $d.fixQ[$q] -ne 4) { $okf = $false; break } }
        if (-not $okf) { continue }
        $i = $k - 5; $j = $k - 10
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $dn1 = ($d.lat[$k] - $d.lat[$i]) * $mm; $de1 = ($d.lon[$k] - $d.lon[$i]) * $mm * $cl
        $dn0 = ($d.lat[$i] - $d.lat[$j]) * $mm; $de0 = ($d.lon[$i] - $d.lon[$j]) * $mm * $cl
        $t1 = [math]::Atan2($de1, $dn1) * 180 / [math]::PI
        $t0 = [math]::Atan2($de0, $dn0) * 180 / [math]::PI
        if ([math]::Abs((Wrap180 ($t1 - $t0))) * 2 -gt $MaxTurn) { continue }
        $tr = Wrap360 $t1
        $s = Wrap180 ($tr - $d.psi_deg[$k])
        $sk.Add($s)
        $skA.Add((Wrap180 ($tr - $d.att_hdg_deg[$k])))
        $skZ.Add((Wrap180 ($tr - $d.az_out[$k])))
        $pv = $d.psi_att[$k]; if ([double]::IsNaN($pv)) { $pv = 0.0 }
        $iv = $d.innov[$k];   if ([double]::IsNaN($iv)) { $iv = 0.0 }
        $gv = $d.gain[$k];    if ([double]::IsNaN($gv)) { $gv = 0.0 }
        $pa.Add($pv); $ino.Add($iv); $gan.Add($gv)
        $ro = [math]::Abs($d.roll_deg[$k])
        $rol.Add($ro)
        $yv = $d.yr[$k];   if ([double]::IsNaN($yv)) { $yv = 0.0 }
        $wv = $d.wq[$k];   if ([double]::IsNaN($wv)) { $wv = 0.0 }
        $rv = $d.roll_bridge_deg[$k]; if ([double]::IsNaN($rv)) { $rv = 0.0 }
        $yrl.Add($yv); $wql.Add($wv); $rbl.Add($rv)
        if ([math]::Abs($yv) -le 1.0) { $sYrLo.Add($s) } else { $sYrHi.Add($s) }
        $av = $d.rl_allowed[$k]; if ([double]::IsNaN($av)) { $av = 0.0 }
        $ap = $d.rl_path[$k];    if ([double]::IsNaN($ap)) { $ap = 0.0 }
        $rla.Add($av); $rlp.Add($ap)
        if ($d.rl_clip[$k] -ge 0.5) { $nClip++; $skClip.Add($s) } else { $nFree++; $skFree.Add($s) }
        if ($ro -le 3.0) { $sLo.Add($s); $pLo.Add($pv) }
        else             { $sHi.Add($s); $pHi.Add($pv) }
        $sr = [string]$d.str.src[$k]
        if ($srcClean.ContainsKey($sr)) { $srcClean[$sr] = $srcClean[$sr] + 1 } else { $srcClean[$sr] = 1 }
        $st = [string]$d.str.state[$k]
        if ($stateClean.ContainsKey($st)) { $stateClean[$st] = $stateClean[$st] + 1 } else { $stateClean[$st] = 1 }
        $bi = [int][math]::Floor((($d.t_ms[$k] - $t0) / 1000.0) / $BinS)
        if ($bi -lt 0) { $bi = 0 }
        if ($bi -ge $nBins) { $bi = $nBins - 1 }
        $bSk[$bi].Add($s); $bPa[$bi].Add($pv); $bRo[$bi].Add($ro)
        if ([double]::IsNaN($azFirst)) { $azFirst = $s }
        $azLast = $s
        $rows.Add([pscustomobject]@{ t = [math]::Round($d.t_ms[$k] / 1000.0, 1); s = $s
            v = $d.v_mps[$k]; wh = $d.wheel_deg[$k]; ro = $d.roll_deg[$k]; rb = $rv
            yr = $yv; wq = $wv; psi = $d.psi_deg[$k]; att = $d.att_hdg_deg[$k]
            tr = $tr; pa = $pv; g = $gv; sr = $sr; st = $st })
    }
    if ($sk.Count -lt 20) { Write-Host ("[skip] {0} - only {1} clean straight frames" -f $f.Name, $sk.Count); continue }

    ''; '================ {0}   ({1} frames, {2} clean straight RTK frames)' -f $f.Name, $n, $sk.Count
    '   clean src   : ' + (($srcClean.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $sk.Count) }) -join '   ')
    '   clean state : ' + (($stateClean.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $sk.Count) }) -join '   ')
    ''
    '   {0,-14} {1,8} {2,8} {3,8} {4,7}' -f 'quantity', 'p50', 'p10', 'p90', 'count'
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'travel-psi',    (Pct $sk 0.5), (Pct $sk 0.1), (Pct $sk 0.9), $sk.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'travel-att',    (Pct $skA 0.5), (Pct $skA 0.1), (Pct $skA 0.9), $skA.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'travel-az_out', (Pct $skZ 0.5), (Pct $skZ 0.1), (Pct $skZ 0.9), $skZ.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'psi_att (fw)',  (Pct $pa 0.5), (Pct $pa 0.1), (Pct $pa 0.9), $pa.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'innov',         (Pct $ino 0.5), (Pct $ino 0.1), (Pct $ino 0.9), $ino.Count
    '   {0,-14} {1,8:N3} {2,8:N3} {3,8:N3} {4,7}' -f 'gain',          (Pct $gan 0.5), (Pct $gan 0.1), (Pct $gan 0.9), $gan.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f '|roll_deg|',    (Pct $rol 0.5), (Pct $rol 0.1), (Pct $rol 0.9), $rol.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f '|roll_bridge|', (Pct $rbl 0.5), (Pct $rbl 0.1), (Pct $rbl 0.9), $rbl.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'yr model',      (Pct $yrl 0.5), (Pct $yrl 0.1), (Pct $yrl 0.9), $yrl.Count
    '   {0,-14} {1,8:N1} {2,8:N1} {3,8:N1} {4,7}' -f 'wheel q wq',    (Pct $wql 0.5), (Pct $wql 0.1), (Pct $wql 0.9), $wql.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'rl_allowed',    (Pct $rla 0.5), (Pct $rla 0.1), (Pct $rla 0.9), $rla.Count
    '   {0,-14} {1,8:N2} {2,8:N2} {3,8:N2} {4,7}' -f 'rl_path',       (Pct $rlp 0.5), (Pct $rlp 0.1), (Pct $rlp 0.9), $rlp.Count
    ''
    '   RATE LIMIT: {0} of {1} clean frames had to be CLIPPED ({2:N0} %)' -f $nClip, ($nClip + $nFree), (100.0 * $nClip / ($nClip + $nFree))
    '               clipped -> travel-psi {0,7:N2} (n {1})     NOT clipped -> {2,7:N2} (n {3})' -f (Pct $skClip 0.5), $skClip.Count, (Pct $skFree 0.5), $skFree.Count
    '   time to walk off the mean skew at rl_allowed: {0:N1} s' -f `
        ([math]::Abs((Pct $sk 0.5)) / [math]::Max((Pct $rla 0.5), 0.05))
    ''
    '   first/last clean frame skew: {0:N2} -> {1:N2} deg   (drift inside the log)' -f $azFirst, $azLast
    '   roll split : |roll|<=3 deg -> travel-psi {0,7:N2}  psi_att {1,7:N2}  (n {2})' -f (Pct $sLo 0.5), (Pct $pLo 0.5), $sLo.Count
    '                |roll| >3 deg -> travel-psi {0,7:N2}  psi_att {1,7:N2}  (n {2})' -f (Pct $sHi 0.5), (Pct $pHi 0.5), $sHi.Count
    '   model split: |yr|<=1 deg/s -> travel-psi {0,7:N2}  (n {1})   |yr|>1 -> {2,7:N2}  (n {3})' -f `
        (Pct $sYrLo 0.5), $sYrLo.Count, (Pct $sYrHi 0.5), $sYrHi.Count
    ''
    '   worst 8 clean frames by |travel-psi|:'
    '        t     v  wheel  roll roll_bdg   yr     wq |   psi     att  travel  psi_att  gain  src'
    foreach ($r in @($rows | Sort-Object { -[math]::Abs($_.s) } | Select-Object -First 8)) {
        '{0,9:N1} {1,5:N1} {2,6:N1} {3,5:N1} {4,8:N1} {5,5:N1} {6,6:N0} | {7,6:N1} {8,7:N1} {9,7:N1} {10,8:N1} {11,5:N2}  {12}' -f `
            $r.t, $r.v, $r.wh, $r.ro, $r.rb, $r.yr, $r.wq, $r.psi, $r.att, $r.tr, $r.pa, $r.g, $r.sr
    }
    ''
    '   trend ({0} s bins) - clean frames only, LIVE share over ALL frames:' -f $BinS
    '     {0,6} {1,5} {2,6} {3,10} {4,9} {5,8} {6,10}' -f 't_s', 'n', 'LIVE%', 'travel-psi', 'psi_att', '|roll|', 'mean|roll|'
    for ($z = 0; $z -lt $nBins; $z++) {
        if ($bAll[$z] -lt 1) { continue }
        $livePct = 100.0 * $bLive[$z] / $bAll[$z]
        $mv = ''
        if ($bRo[$z].Count -gt 3) {
            $sum = 0.0
            foreach ($x in $bRo[$z]) { $sum += $x }
            $mv = '{0:N2}' -f ($sum / $bRo[$z].Count)
        }
        '     {0,6} {1,5} {2,5:N0}% {3,10:N2} {4,9:N2} {5,8:N2} {6,10}' -f `
            ($z * $BinS), $bSk[$z].Count, $livePct, (Pct $bSk[$z] 0.5), (Pct $bPa[$z] 0.5), (Pct $bRo[$z] 0.5), $mv
    }
}
