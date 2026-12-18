param([string]$Match = '2026-10-04 20-5|2026-10-04 21-0', [double]$MinV = 0.6, [double]$BinS = 10)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src', 'roll_susp', 'imu_flags')
# =================================================================================
# WHERE is the machine diagonal?   (operator 2026-10-05: "an vielen Stellen mit und
# ohne RTK schraeg"; AgOpenGPS carries a FIXED +88 deg dualHeadingOffset)
# ---------------------------------------------------------------------------------
# The skew the operator SEES is the angle between the real travel direction and the
# heading AgOpenGPS works with:
#
#     skew = travel - (az_out + 88)
#
# so with a fixed AOG offset of +88 the firmware has to deliver az_out == travel - 88.
# The average over the clean RTK frames is 88.45 (=> 0.45 deg, invisible), so "many
# places" can only mean LOCAL excursions - this tool resolves them in time/place:
#   * 10 s bins: n, state mix, skew p10/p50/p90  -> WHEN
#   * worst episodes: contiguous runs |skew| > 2 deg -> WHERE and in WHICH state
#   * the channel block answers "what is published at all": az_out - att (0 = pure
#     pass-through), az_out - psi, and which roll source is in use
# travel = the position chord over 0.5 s (5 frames), straight only (the 1 s turn rate
# below 8 deg), forward, v >= MinV. Relative geometry is RTK independent.
# =================================================================================
$AOGOFF = 88.0
$mm = 111320.0
$MAXTURN = 8.0

foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { Write-Host ('[skip] ' + $f.Name); continue }
    if ($null -eq $d -or $d.n -lt 200) { continue }
    $n = $d.n; $t0 = $d.t_ms[0]

    $idx = New-Object System.Collections.Generic.List[int]
    $sk = New-Object System.Collections.Generic.List[double]
    $dAz = New-Object System.Collections.Generic.List[double]   # az_out - att_hdg_deg
    $dPsi = New-Object System.Collections.Generic.List[double]  # az_out - psi_deg
    $aD = New-Object System.Collections.Generic.List[double]    # travel - att_hdg_deg
    $cD = New-Object System.Collections.Generic.List[double]    # travel - cog_deg (receiver's OWN course)
    $rImu = New-Object System.Collections.Generic.List[double]
    $rRcv = New-Object System.Collections.Generic.List[double]
    $srcMix = @{}

    for ($k = 10; $k -lt $n; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if ($d.rev[$k] -ne 0) { continue }
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $i = $k - 5; $j = $k - 10
        $dn1 = ($d.lat[$k] - $d.lat[$i]) * $mm; $de1 = ($d.lon[$k] - $d.lon[$i]) * $mm * $cl
        $dn0 = ($d.lat[$i] - $d.lat[$j]) * $mm; $de0 = ($d.lon[$i] - $d.lon[$j]) * $mm * $cl
        $t1 = [math]::Atan2($de1, $dn1) * 180 / [math]::PI
        $t0v = [math]::Atan2($de0, $dn0) * 180 / [math]::PI
        if ([math]::Abs((Wrap180 ($t1 - $t0v))) * 2 -gt $MAXTURN) { continue }
        $idx.Add($k)
        $sk.Add((Wrap180 ((Wrap360 $t1) - $d.az_out[$k] - $AOGOFF)))
        $dAz.Add((Wrap180 ($d.az_out[$k] - $d.att_hdg_deg[$k])))
        $dPsi.Add((Wrap180 ($d.az_out[$k] - $d.psi_deg[$k])))
        $aD.Add((Wrap180 ((Wrap360 $t1) - $d.att_hdg_deg[$k])))
        $cD.Add((Wrap180 ((Wrap360 $t1) - $d.cog_deg[$k])))
        if (-not [double]::IsNaN($d.imu_roll[$k])) { $rImu.Add($d.imu_roll[$k]) }
        if (-not [double]::IsNaN($d.roll_deg[$k])) { $rRcv.Add($d.roll_deg[$k]) }
        $x = [string]$d.str.roll_src[$k]; if ($srcMix.ContainsKey($x)) { $srcMix[$x]++ } else { $srcMix[$x] = 1 }
    }
    if ($sk.Count -lt 30) { Write-Host ('[skip] {0} - only {1} straight frames' -f $f.Name, $sk.Count); continue }

    ''; '================ {0}   ({1} HR-Frames)' -f $f.Name, $n
    $over2 = 0; foreach ($x in $sk) { if ([math]::Abs($x) -gt 2.0) { $over2++ } }
    '   straight frames used {0}   skew = travel - (az_out + {1})   p50 {2:N2}  p10 {3:N2}  p90 {4:N2}  |skew|>2 deg: {5:N0}%' -f `
        $sk.Count, $AOGOFF, (Pct $sk 0.5), (Pct $sk 0.1), (Pct $sk 0.9), (100.0 * $over2 / $sk.Count)
    '   channel check: az_out-att p50 {0:N2} (0 = pure pass-through)   az_out-psi p50 {1:N2}' -f (Pct $dAz 0.5), (Pct $dPsi 0.5)
    '   travel-att p50 {0:N2}   travel-cog p50 {1:N2}   (cog = the receiver''s OWN course: if it agrees with the chord, the POSITIONS are fine and the difference to att is an AZIMUTH error)' -f `
        (Pct $aD 0.5), (Pct $cD 0.5)
    '   roll: imu_roll p50 {0:N2}   roll_deg(Empf) p50 {1:N2}   roll_src: {2}' -f (Pct $rImu 0.5), (Pct $rRcv 0.5), `
        (($srcMix.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $sk.Count) }) -join '  ')

    # ---------------- 10 s bins ----------------------------------------------------
    $nb = [int][math]::Floor((($d.t_ms[$n - 1] - $t0) / 1000.0) / $BinS) + 1
    $bS = @(); $bSt = @(); $bA = @(); $bC = @(); $bAll = @(0) * $nb; $bLive = @(0) * $nb
    for ($q = 0; $q -lt $nb; $q++) {
        $bS += ,(New-Object System.Collections.Generic.List[double])
        $bA += ,(New-Object System.Collections.Generic.List[double])
        $bC += ,(New-Object System.Collections.Generic.List[double])
        $bSt += @{}
    }
    for ($k = 0; $k -lt $n; $k++) {
        $bi = [int][math]::Floor((($d.t_ms[$k] - $t0) / 1000.0) / $BinS); if ($bi -ge $nb) { $bi = $nb - 1 }
        if ($bi -lt 0) { $bi = 0 }
        $bAll[$bi] = $bAll[$bi] + 1
        if ([string]$d.str.state[$k] -eq 'LIVE') { $bLive[$bi] = $bLive[$bi] + 1 }
    }
    for ($x = 0; $x -lt $sk.Count; $x++) {
        $k = $idx[$x]
        $bi = [int][math]::Floor((($d.t_ms[$k] - $t0) / 1000.0) / $BinS); if ($bi -ge $nb) { $bi = $nb - 1 }
        $bS[$bi].Add($sk[$x]); $bA[$bi].Add($aD[$x]); $bC[$bi].Add($cD[$x])
        $s = [string]$d.str.state[$k]; if ($bSt[$bi].ContainsKey($s)) { $bSt[$bi][$s]++ } else { $bSt[$bi][$s] = 1 }
    }
    ''; '   skew over time ({0} s bins):' -f $BinS
    '     {0,5} {1,5} {2,6} {3,8} {4,8} {5,8} {6,9} {7,9}   {8}' -f 't_s', 'n', 'LIVE%', 'skew p50', 'p10', 'p90', 'trav-att', 'trav-cog', 'states in the straight frames'
    for ($z = 0; $z -lt $nb; $z++) {
        if ($bAll[$z] -lt 1) { continue }
        $stx = (($bSt[$z].GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { $_.Key }) -join ',')
        '     {0,5} {1,5} {2,5:N0}% {3,8:N2} {4,8:N2} {5,8:N2} {6,9:N2} {7,9:N2}   {8}' -f `
            ($z * $BinS), $bS[$z].Count, (100.0 * $bLive[$z] / $bAll[$z]), (Pct $bS[$z] 0.5), (Pct $bS[$z] 0.1), (Pct $bS[$z] 0.9), `
            (Pct $bA[$z] 0.5), (Pct $bC[$z] 0.5), $stx
    }

    # ---------------- worst episodes ----------------------------------------------
    $eps = New-Object System.Collections.Generic.List[object]
    $run = New-Object System.Collections.Generic.List[int]
    for ($x = 0; $x -lt $sk.Count; $x++) {
        if ([math]::Abs($sk[$x]) -gt 2.0) { $run.Add($x) }
        else {
            if ($run.Count -ge 2) { $eps.Add(@($run[0], $run[$run.Count - 1])) }
            $run = New-Object System.Collections.Generic.List[int]
        }
    }
    if ($run.Count -ge 2) { $eps.Add(@($run[0], $run[$run.Count - 1])) }
    ''; '   worst episodes (>= 2 consecutive straight frames with |skew| > 2 deg):'
    '     {0,7} {1,7} {2,4} {3,8} {4,6} {5,7} {6,7} {7,8} {8,8}  {9}' -f 't_from', 't_to', 'n', 'skew p50', 'v', 'wheel', 'rollEmp', 'trav-att', 'trav-cog', 'state/src/roll_src'
    $rows = @()
    foreach ($e in $eps) {
        $a = $e[0]; $b = $e[1]
        $ss = New-Object System.Collections.Generic.List[double]
        $vv = New-Object System.Collections.Generic.List[double]
        $ww = New-Object System.Collections.Generic.List[double]
        $rr = New-Object System.Collections.Generic.List[double]
        $aa = New-Object System.Collections.Generic.List[double]
        $cc = New-Object System.Collections.Generic.List[double]
        $stx = @{}
        for ($x = $a; $x -le $b; $x++) {
            $k = $idx[$x]
            $ss.Add($sk[$x]); $vv.Add($d.v_mps[$k]); $ww.Add($d.wheel_deg[$k])
            $aa.Add($aD[$x]); $cc.Add($cD[$x])
            if (-not [double]::IsNaN($d.roll_deg[$k])) { $rr.Add($d.roll_deg[$k]) }
            $s2 = '{0}/{1}/{2}' -f [string]$d.str.state[$k], [string]$d.str.src[$k], [string]$d.str.roll_src[$k]
            if ($stx.ContainsKey($s2)) { $stx[$s2]++ } else { $stx[$s2] = 1 }
        }
        $rows += [pscustomobject]@{
            t  = [math]::Round(($d.t_ms[$idx[$a]] - $t0) / 1000.0, 1)
            t2 = [math]::Round(($d.t_ms[$idx[$b]] - $t0) / 1000.0, 1)
            n  = ($b - $a + 1); s = (Pct $ss 0.5); v = (Pct $vv 0.5); w = (Pct $ww 0.5); r = (Pct $rr 0.5)
            aa = (Pct $aa 0.5); cc = (Pct $cc 0.5)
            k  = (($stx.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { $_.Key }) -join ' ')
        }
    }
    foreach ($r in @($rows | Sort-Object { -[math]::Abs($_.s) } | Select-Object -First 10)) {
        '     {0,7:N1} {1,7:N1} {2,4} {3,8:N2} {4,6:N2} {5,7:N1} {6,7:N1} {7,8:N2} {8,8:N2}  {9}' -f `
            $r.t, $r.t2, $r.n, $r.s, $r.v, $r.w, $r.r, $r.aa, $r.cc, $r.k
    }
    if ($rows.Count -eq 0) { '     (keine)' }
}
