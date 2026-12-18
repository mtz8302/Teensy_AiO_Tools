param([Parameter(Mandatory = $true)][string]$Match, [double]$From = 0, [double]$To = 1e9, [double]$MinV = 0.6)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src', 'roll_susp', 'imu_flags')
# =================================================================================
# _whybin.ps1 - dump EVERY HR column (as a percentile) for one time window, so two
# windows of the same drive can be diffed column by column.
#   powershell -File tools\analysis\_whybin.ps1 -Match '2026-10-04 21-0' -From 80 -To 111
#   powershell -File tools\analysis\_whybin.ps1 -Match '2026-10-04 21-0' -From 45 -To 75
# The travel metrics use the same 0.5 s position chord as _skewmap.ps1:
#   trav-psi  = the skew AgOpenGPS shows (AOG offset cancels: skew = trav-psi +-0.2),
#   trav-att  = geometry of the receiver's dual heading against the real travel,
#   trav-cog  = the receiver's OWN course against the chord (0 => the positions and the
#               chord are trustworthy, so the deviation sits in psi, not in the fixes).
# =================================================================================
$mm = 111320.0
function Avg($a) {
    $s = @($a | Where-Object { -not [double]::IsNaN($_) })
    if ($s.Count -eq 0) { return [double]::NaN }
    return ($s | Measure-Object -Average).Average
}
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { Write-Host ('[skip] ' + $f.Name); continue }
    if ($null -eq $d -or $d.n -lt 100) { continue }
    $n = $d.n; $t0 = $d.t_ms[0]

    $keep = New-Object System.Collections.Generic.List[int]
    for ($k = 0; $k -lt $n; $k++) {
        $ts = ($d.t_ms[$k] - $t0) / 1000.0
        if ($ts -lt $From -or $ts -gt $To) { continue }
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if ($d.rev[$k] -ne 0) { continue }
        $keep.Add($k)
    }
    ''; '====== {0}   window {1:N0}...{2:N0} s   n={3} frames (v>={4}, forward)' -f $f.Name, $From, $To, $keep.Count, $MinV
    if ($keep.Count -lt 10) { continue }

    $tp = New-Object System.Collections.Generic.List[double]
    $ta = New-Object System.Collections.Generic.List[double]
    $tc = New-Object System.Collections.Generic.List[double]
    foreach ($k in $keep) {
        if ($k -lt 10) { continue }
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $i = $k - 5
        $dn = ($d.lat[$k] - $d.lat[$i]) * $mm; $de = ($d.lon[$k] - $d.lon[$i]) * $mm * $cl
        $tt = (Wrap360 ([math]::Atan2($de, $dn) * 180 / [math]::PI))
        $tp.Add((Wrap180 ($tt - $d.psi_deg[$k])))
        $ta.Add((Wrap180 ($tt - $d.att_hdg_deg[$k])))
        $tc.Add((Wrap180 ($tt - $d.cog_deg[$k])))
    }
    '   trav-psi p50 {0,7:N2}   trav-att p50 {1,7:N2}   trav-cog p50 {2,7:N2}' -f (Pct $tp 0.5), (Pct $ta 0.5), (Pct $tc 0.5)

    # ---- derived quantities computed PER FRAME (p50 of the derived value, not of
    #      already-averaged columns - otherwise the columns belong to different frames):
    #   att+mount = the body heading the ATTITUDE implies (mount = the bridge's dual
    #               offset, so trav-(att+mount) is the attitude's own body-heading error)
    #   az-(psi+mount) = 0 while az_out is really psi - the offset (else the publish path
    #               is doing something else)
    $dl = New-Object System.Collections.Generic.List[double]
    $dam = New-Object System.Collections.Generic.List[double]
    $dai = New-Object System.Collections.Generic.List[double]
    $dpi = New-Object System.Collections.Generic.List[double]
    $div = New-Object System.Collections.Generic.List[double]
    $ddd = New-Object System.Collections.Generic.List[double]
    foreach ($k in $keep) {
        if ($k -lt 10) { continue }
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $i = $k - 5
        $dn = ($d.lat[$k] - $d.lat[$i]) * $mm; $de = ($d.lon[$k] - $d.lon[$i]) * $mm * $cl
        $tt = (Wrap360 ([math]::Atan2($de, $dn) * 180 / [math]::PI))
        $dl.Add((Wrap180 ($tt - $d.psi_deg[$k])))
        $dam.Add((Wrap180 ($tt - (Wrap360 ($d.att_hdg_deg[$k] + $d.mount_deg[$k])))))
        $dai.Add((Wrap180 ($d.az_out[$k] - (Wrap360 ($d.psi_deg[$k] + $d.mount_deg[$k])))))
        $dpi.Add($d.psi_att[$k]); $div.Add($d.innov[$k]); $ddd.Add($d.dirdev[$k])
    }
    '   trav-psi {0,7:N2} (= the skew AOG shows)   trav-(att+mount) {1,7:N2} (= attitude body err)   az-(psi+mount) {2,7:N2} (=0 => publish path ok)' -f `
        (Pct $dl 0.5), (Pct $dam 0.5), (Pct $dai 0.5)
    '   psi_att {0,7:N2} (= psi - attitude body heading, must stay ~0)   innov {1,7:N2}   dirdev {2,7:N2}   mean trav-psi {3,7:N2}' -f `
        (Pct $dpi 0.5), (Pct $div 0.5), (Pct $ddd 0.5), (($dl | Where-Object { -not [double]::IsNaN($_) } | Measure-Object -Average).Average)

    # ---- is psi in a MODEL driven steady state? ------------------------------------
    # A persistent offset between psi and its own measurements can only survive while the
    # model re-injects it as fast as the Kalman correction removes it:
    #     |gain * innov| * tickRate   vs   |model yaw rate|
    # Both in deg/s. If they match, the offset IS a false rate (wheel angle zero/scale or
    # geometry). If the correction rate is ~0 instead, psi is stuck by the gating.
    $crate = New-Object System.Collections.Generic.List[double]
    $mrate = New-Object System.Collections.Generic.List[double]
    $mdevL = New-Object System.Collections.Generic.List[double]
    foreach ($k in $keep) {
        if ($d.gain[$k] -lt 0.0) { continue }
        $crate.Add([math]::Abs($d.gain[$k] * $d.innov[$k]) * 10.3)
        $mrate.Add([math]::Abs($d.yr[$k]))
        $mdevL.Add($d.mdev[$k])
    }
    '   correction rate p50 {0,6:N2} deg/s (= |gain*innov|*tickRate)   model |yr| p50 {1,6:N2} deg/s   mdev p50 {2,6:N2}   (match => the offset is a FALSE MODEL RATE)' -f `
        (Pct $crate 0.5), (Pct $mrate 0.5), (Pct $mdevL 0.5)

    # ---- psi BUDGET with sign: what really moves psi -------------------------------
    # realized dpsi = psi[k]-psi[k-1] over the true dt. If  model yr + correction ~ 0
    # while the REALIZED change is ~ 0 as well, the offset is held by the prediction, i.e.
    # by a FALSE YAW RATE (wheel angle zero / scale / geometry) - that is a heading offset
    # the filter can never remove, however long it runs.
    $sY = New-Object System.Collections.Generic.List[double]
    $sC = New-Object System.Collections.Generic.List[double]
    $sD = New-Object System.Collections.Generic.List[double]
    for ($x = 1; $x -lt $keep.Count; $x++) {
        $k = $keep[$x]
        $dtf = ($d.t_ms[$k] - $d.t_ms[$k - 1]) / 1000.0
        if ($dtf -le 0.001 -or $dtf -gt 1.0) { continue }
        $rate = 1.0 / $dtf
        $sY.Add($d.yr[$k])
        if ($d.gain[$k] -ge 0.0) { $sC.Add($d.gain[$k] * $d.innov[$k] * $rate) }
        $sD.Add((Wrap180 ($d.psi_deg[$k] - $d.psi_deg[$k - 1])) * $rate)
    }
    '   SIGNED mean deg/s: model yr {0,7:N2}   correction {1,7:N2}   realized dpsi {2,7:N2}   resid {3,7:N2}   (yr+corr~0 AND realized~0 => FALSE MODEL RATE holds the offset)' -f `
        (Avg $sY), (Avg $sC), (Avg $sD), ((Avg $sD) - (Avg $sC))

    # ---- MOVEMENT test: does psi follow the attitude at all? ------------------------
    # ratio = sum|dpsi| / sum|datt|. ~1 with a constant offset => the attitude DOES reach
    # psi and the offset is added elsewhere (conversion/mount). ~0 => psi is frozen and
    # the attitude never gets through, however good it is.
    $ad = New-Object System.Collections.Generic.List[double]
    $am = New-Object System.Collections.Generic.List[double]
    for ($x = 1; $x -lt $keep.Count; $x++) {
        $k = $keep[$x]
        if ($k -lt 1) { continue }
        $dtf = ($d.t_ms[$k] - $d.t_ms[$k - 1]) / 1000.0
        if ($dtf -le 0.001 -or $dtf -gt 1.0) { continue }
        $ad.Add([math]::Abs((Wrap180 ($d.psi_deg[$k] - $d.psi_deg[$k - 1]))))
        $am.Add([math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1]))))
    }
    $sp = (($ad | Where-Object { -not [double]::IsNaN($_) }) | Measure-Object -Sum).Sum
    $sa = (($am | Where-Object { -not [double]::IsNaN($_) }) | Measure-Object -Sum).Sum
    $frz = 0; foreach ($x in $ad) { if ($x -lt 0.01) { $frz++ } }
    '   MOVEMENT: |dpsi| p50 {0,6:N2}  |datt| p50 {1,6:N2} deg/frame   sum|dpsi|/sum|datt| {2,6:N2}   psi still (|dpsi|<0,01) in {3:N0}% der Frames' -f `
        (Pct $ad 0.5), (Pct $am 0.5), ($sp / $sa), (100.0 * $frz / [math]::Max(1, $ad.Count))
    ''
    # string column mixes first - they explain the numbers below
    foreach ($c in $script:StrCols) {
        if ($null -eq $d.str[$c]) { continue }
        $mix = @{}
        foreach ($k in $keep) { $x = [string]$d.str[$c][$k]; if ($mix.ContainsKey($x)) { $mix[$x]++ } else { $mix[$x] = 1 } }
        '   {0,-11} {1}' -f $c, (($mix.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0}:{1:N0}%' -f $_.Key, (100.0 * $_.Value / $keep.Count) }) -join '  ')
    }
    ''
    # every numeric column, p50 (and p10/p90 where the value moves) - 4 per line
    $buf = ''
    $cnt = 0
    foreach ($nm in $d.names) {
        if ($nm -eq 'HR_HDR' -or $script:StrCols -contains $nm) { continue }
        $v = $d.($nm)
        if ($null -eq $v) { continue }
        $lst = New-Object System.Collections.Generic.List[double]
        foreach ($k in $keep) { $lst.Add([double]$v[$k]) }
        $buf += ' {0,-16}{1,9:N2}' -f $nm, (Pct $lst 0.5)
        $cnt++
        if ($cnt % 4 -eq 0) { '   ' + $buf.TrimStart(); $buf = '' }
    }
    if ($buf.Trim().Length -gt 0) { '   ' + $buf.TrimStart() }
}
