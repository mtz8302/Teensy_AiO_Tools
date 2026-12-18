param([string]$Filter = '2026-10-03 16*', [double]$Offset = 88.3, [double]$MinV = 1.0,
      [double]$StandstillV = 0.15, [double]$StandstillMs = 300)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# REVERSAL DETECTION: replay of HeadingBridge::updateDirectionState() on real logs,
# BASE (today) vs FIX (standstill re-seed). Analysis only.
# ---------------------------------------------------------------------------------
# Constants taken from the firmware:
#   minSpeedForDirection 1.0 m/s   dirMinDistanceM 0.25   dirMaxDistanceM 0.5
#   dirSigmaFactor 5.0             maxPositionAgeMs 500
#   reverseDetectDeg 90            directionChangeDeg 28.6   directionFilterAlpha 0.2
#   reverseConfirmDeg 120          reverseClearDeg 60        dirVotesNeeded 2
#   dirCogCrossCheckDeg 45         dirSpeedTolFrac 0.5       dirSpeedTolM 0.4
#
# Approximations, all in the direction of being GENEROUS to BASE:
#   * status.attitudeTrusted  -> qf == 4
#   * the firmware runs at 100 Hz, the log at 10 Hz. The decision itself is displacement
#     gated (needM >= 0.25 m), so the number of EVALUATIONS is reproduced.
# MODELLED for BOTH variants (it must be modelled, or BASE looks far worse than it really is,
# because the emergency clear is what releases a stale REVERSE in the firmware):
#   * updateTravelWitness()  (firmware 3230-3282)
#   * the emergency clear    (firmware 2510-2527, "forward always wins at once")
#   * the travelSolid veto   (firmware 2533-2535 / 2577-2581)
# NOT modelled: status.posFallbackActive (approximated from the logged `pfb` column).
#
# Truth (independent of every filter), same definition as kturn.ps1:
#   travelTruth = direction of the position chord over 0.5 s
#   body        = att_hdg_deg + Offset            (the dual antenna is never mirrored)
#   truthRev    = |wrap(travelTruth - body)| > 120 deg
# =================================================================================

function BuildTruth($d) {
    $n = $d.n; $mm = 111320.0; $w = 5
    $truth = New-Object int[] $n
    for ($k = 0; $k -lt $n; $k++) { $truth[$k] = -1 }
    for ($k = $w; $k -lt $n; $k++) {
        $i = $k - $w
        if ($d.qf[$k] -ne 4 -or $d.qf[$i] -ne 4 -or $d.fixQ[$k] -lt 4) { continue }
        if ($d.v_mps[$k] -lt 0.25) { continue }
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $dn = ($d.lat[$k] - $d.lat[$i]) * $mm; $de = ($d.lon[$k] - $d.lon[$i]) * $mm * $cl
        if ([math]::Sqrt($dn * $dn + $de * $de) -lt 0.25) { continue }
        $trav = Wrap360 ([math]::Atan2($de, $dn) * 180 / [math]::PI)
        $body = Wrap360 ($d.att_hdg_deg[$k] + $Offset)
        $dev = [math]::Abs((Wrap180 ($trav - $body)))
        $truth[$k] = if ($dev -gt 120) { 1 } else { 0 }
    }
    return $truth
}

function Score($truth, $flag) {
    $tp = 0; $fp = 0; $fn = 0; $tn = 0
    for ($k = 0; $k -lt $truth.Count; $k++) {
        if ($truth[$k] -lt 0 -or $flag[$k] -lt 0) { continue }
        if ($truth[$k] -eq 1) { if ($flag[$k] -eq 1) { $tp++ } else { $fn++ } }
        else { if ($flag[$k] -eq 1) { $fp++ } else { $tn++ } }
    }
    return @{ tp = $tp; fp = $fp; fn = $fn; tn = $tn }
}

function Replay($d, [bool]$fix, [double]$StandstillV, [double]$StandstillMs, [double]$MinV, [double]$Offset) {
    $n = $d.n; $mm = 111320.0
    $flag = New-Object int[] $n
    for ($i = 0; $i -lt $n; $i++) { $flag[$i] = -1 }
    $refLat = 0.0; $refLon = 0.0; $refMs = 0; $refValid = $false
    $ema = 0.0; $init = $false; $votes = 0; $rev = $false
    $standMs = 0.0; $reseed = $false; $evals = 0; $reseeds = 0
    # updateTravelWitness() state (firmware 3230-3282) - modelled so the emergency clear and
    # the travelSolid veto are FAIR for both variants instead of being missing from BASE.
    $twRefLat = 0.0; $twRefLon = 0.0; $twRefMs = 0; $twRefHdg = 0.0; $twRefValid = $false
    $twDeg = 0.0; $twFresh = $false
    for ($k = 1; $k -lt $n; $k++) {
        $dtMs = $d.t[$k] - $d.t[$k - 1]
        # --- updateTravelWitness() (firmware calls it FIRST, before the speed gate) --------
        $twFresh = $false
        if (-not (($d.fixQ[$k] -gt 0) -and ($d.pos_age_ms[$k] -le 500))) {
            $twRefValid = $false
        } elseif ($d.v_mps[$k] -lt 1.0) {
            # creeping: the witness says nothing, the last value is kept
        } elseif (-not $twRefValid) {
            $twRefLat = $d.lat[$k]; $twRefLon = $d.lon[$k]; $twRefMs = $d.t[$k]; $twRefHdg = $d.psi_deg[$k]
            $twRefValid = $true
        } else {
            $clw = [math]::Cos($d.lat[$k] * [math]::PI / 180)
            $wN = ($d.lat[$k] - $twRefLat) * $mm; $wE = ($d.lon[$k] - $twRefLon) * $mm * $clw
            $net = [math]::Sqrt($wN * $wN + $wE * $wE)
            if ($net -ge 1.0) {
                $dtW = ($d.t[$k] - $twRefMs) / 1000.0
                $okW = $true
                if ($dtW -gt 0.05) {
                    $expW = $d.v_mps[$k] * $dtW
                    if ([math]::Abs($net - $expW) -gt (0.5 * $expW + 0.4)) { $okW = $false }
                }
                if (-not $okW) {
                    $twRefLat = $d.lat[$k]; $twRefLon = $d.lon[$k]; $twRefMs = $d.t[$k]; $twRefHdg = $d.psi_deg[$k]
                } else {
                    $twTrav = Wrap360 ([math]::Atan2($wE, $wN) * 180 / [math]::PI)
                    if ([math]::Abs((Wrap180 ($twTrav - $twRefHdg))) -le 30.0) { $twDeg = $twTrav; $twFresh = $true }
                    $twRefLat = $d.lat[$k]; $twRefLon = $d.lon[$k]; $twRefMs = $d.t[$k]; $twRefHdg = $twTrav
                }
            }
        }
        if ($fix) {
            if ($d.v_mps[$k] -lt $StandstillV) {
                $standMs += $dtMs
                if ($standMs -ge $StandstillMs) { $reseed = $true }
            } elseif ($standMs -gt 0) { $standMs = 0.0 }
        }
        $posOk = ($d.fixQ[$k] -gt 0) -and ($d.pos_age_ms[$k] -le 500) -and ($d.pfb[$k] -eq 0)
        if (-not ($posOk -and ($d.v_mps[$k] -ge $MinV) -and ($d.qf[$k] -eq 4))) {
            $refValid = $false
            $flag[$k] = if ($rev) { 1 } else { 0 }
            continue
        }
        if (-not $refValid) {
            $refLat = $d.lat[$k]; $refLon = $d.lon[$k]; $refMs = $d.t[$k]; $refValid = $true
            $flag[$k] = if ($rev) { 1 } else { 0 }; continue
        }
        $cl = [math]::Cos($d.lat[$k] * [math]::PI / 180)
        $dN = ($d.lat[$k] - $refLat) * $mm; $dE = ($d.lon[$k] - $refLon) * $mm * $cl
        $dist = [math]::Sqrt($dN * $dN + $dE * $dE)
        $dtRef = ($d.t[$k] - $refMs) / 1000.0
        if ($dtRef -gt 0.05) {
            $exp = $d.v_mps[$k] * $dtRef
            if ([math]::Abs($dist - $exp) -gt (0.5 * $exp + 0.4)) {
                $refLat = $d.lat[$k]; $refLon = $d.lon[$k]; $refMs = $d.t[$k]
                $flag[$k] = if ($rev) { 1 } else { 0 }; continue
            }
        }
        $needM = 5.0 * $d.pos_sigma_m[$k]
        if ($needM -lt 0.25) { $needM = 0.25 }
        if ($needM -gt 0.5) { $needM = 0.5 }
        if ($dist -lt $needM) { $flag[$k] = if ($rev) { 1 } else { 0 }; continue }
        $travel = Wrap360 ([math]::Atan2($dE, $dN) * 180 / [math]::PI)
        $refLat = $d.lat[$k]; $refLon = $d.lon[$k]; $refMs = $d.t[$k]
        if ([math]::Abs((Wrap180 ($travel - $d.cog_deg[$k]))) -gt 45) { $flag[$k] = if ($rev) { 1 } else { 0 }; continue }
        $evals++
        $raw = [math]::Abs((Wrap180 ($d.psi_deg[$k] - $travel)))
        $attBody = Wrap360 ($d.att_hdg_deg[$k] + $Offset)
        $attDev = [math]::Abs((Wrap180 ($travel - $attBody)))
        $wf = ($attDev -le 60.0); $wr = ($attDev -ge 120.0)

        # Emergency clear (firmware 2510): forward always wins AT ONCE. It needs the attitude
        # witness AND a FRESH position witness while moving fast enough. Without this the
        # comparison would be unfair - it is what clears a stale REVERSE in the real firmware.
        if ($rev -and $twFresh -and ($d.v_mps[$k] -ge $MinV)) {
            $devFront = [math]::Abs((Wrap180 ($twDeg - $attBody)))
            if ($devFront -le 60.0) { $rev = $false; $votes = 0 }
        }
        # Solid travel vector (firmware 2533): a fresh witness that agrees with the travel
        # vector this evaluation is based on.
        $travelSolid = $twFresh -and ([math]::Abs((Wrap180 ($travel - $twDeg))) -le 30.0)

        if ((-not $init) -or ($fix -and $reseed)) {
            if ($fix -and $reseed) { $reseed = $false; $reseeds++ }
            $ema = $raw; $init = $true; $votes = 0
            $rev = if ($wf) { $false } elseif ($wr) { $true } else { $raw -gt 90.0 }
            $flag[$k] = if ($rev) { 1 } else { 0 }
            continue
        }
        $ema += 0.2 * ($raw - $ema)
        if ([math]::Abs($ema - $raw) -gt 28.6) { $flag[$k] = if ($rev) { 1 } else { 0 }; continue }
        $want = ($ema -gt 90.0)
        if ($wr -and -not $rev) { $want = $true }
        if ($wf) { $want = $false }
        if ($want -ne $rev) {
            if (-not $wr) { $votes = 0; $flag[$k] = if ($rev) { 1 } else { 0 }; continue }
            # needs a SOLID travel vector where a fresh witness exists (firmware 2577)
            if ($want -and $twFresh -and (-not $travelSolid)) { $votes = 0; $flag[$k] = if ($rev) { 1 } else { 0 }; continue }
            $votes++
            if ($votes -lt 2) { $flag[$k] = if ($rev) { 1 } else { 0 }; continue }
            $votes = 0; $rev = $want
        } else { $votes = 0 }
        $flag[$k] = if ($rev) { 1 } else { 0 }
    }
    return @{ flag = $flag; evals = $evals; reseeds = $reseeds }
}


foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 100) { continue }
    $n = $d.n
    $truth = BuildTruth $d
    $base = Replay $d $false $StandstillV $StandstillMs $MinV $Offset
    $fix = Replay $d $true $StandstillV $StandstillMs $MinV $Offset
    $sb = Score $truth $base.flag
    $sf = Score $truth $fix.flag
    $nT = @($truth | Where-Object { $_ -eq 1 }).Count
    ''
    '================ {0}   ({1} frames)' -f $f.Name, $n
    '   truth-reverse frames {0}   |   BASE  tp {1,4}  fn {2,4}  fp {3,4}   |   FIX  tp {4,4}  fn {5,4}  fp {6,4}' -f `
        $nT, $sb.tp, $sb.fn, $sb.fp, $sf.tp, $sf.fn, $sf.fp
    '   evaluations: BASE {0}   FIX {1}   standstill re-seeds {2}' -f $base.evals, $fix.evals, $fix.reseeds

    $segs = New-Object System.Collections.Generic.List[object]
    $s0 = -1; $last = -1
    for ($k = 0; $k -lt $n; $k++) {
        if ($truth[$k] -eq 1) {
            if ($s0 -lt 0) { $s0 = $k }
            elseif (($d.t[$k] - $d.t[$last]) / 1000.0 -gt 1.5) { $segs.Add(@($s0, $last)); $s0 = $k }
            $last = $k
        }
    }
    if ($s0 -ge 0) { $segs.Add(@($s0, $last)) }
    $segs = @($segs | Where-Object { ($d.t[$_[1]] - $d.t[$_[0]]) / 1000.0 -ge 1.0 })
    '   truth-reversal segments >= 1 s: {0}' -f $segs.Count
    '      t_s    dur   v_p50 | BASE set  flag | FIX set   flag | max|psi-att| in seg / 10 s after'
    foreach ($sg in $segs) {
        $a = $sg[0]; $b = $sg[1]
        $vs = @(); for ($k = $a; $k -le $b; $k++) { $vs += $d.v_mps[$k] }
        $setB = -1; for ($k = [math]::Max(0, $a - 30); $k -le $b; $k++) { if ($base.flag[$k] -eq 1) { $setB = $k; break } }
        $setF = -1; for ($k = [math]::Max(0, $a - 30); $k -le $b; $k++) { if ($fix.flag[$k] -eq 1) { $setF = $k; break } }
        $e1 = @(); for ($k = $a; $k -le $b; $k++) { $e1 += [math]::Abs((Wrap180 ($d.psi_deg[$k] - (Wrap360 ($d.att_hdg_deg[$k] + $Offset))))) }
        $e2 = @(); for ($k = $b; $k -le [math]::Min($n - 1, $b + 100); $k++) { $e2 += [math]::Abs((Wrap180 ($d.psi_deg[$k] - (Wrap360 ($d.att_hdg_deg[$k] + $Offset))))) }
        $tb = 'NEVER'; $fb = 0
        if ($setB -ge 0) { $tb = '{0:N1}s' -f (($d.t[$setB] - $d.t[$a]) / 1000.0); $fb = $base.flag[$b] }
        $tf = 'NEVER'; $ff = 0
        if ($setF -ge 0) { $tf = '{0:N1}s' -f (($d.t[$setF] - $d.t[$a]) / 1000.0); $ff = $fix.flag[$b] }
        '      {0,6:N1} {1,5:N1}s {2,6:N2} | {3,8} {4,5} | {5,8} {6,5} | {7,5:N0} / {8,5:N0}' -f `
            ($d.t[$a] / 1000.0), (($d.t[$b] - $d.t[$a]) / 1000.0), (Pct $vs 0.5), `
            $tb, $fb, $tf, $ff, (($e1 | Measure-Object -Maximum).Maximum), (($e2 | Measure-Object -Maximum).Maximum)
    }

    # --- WHERE are the false reversals? This is the crawl-safety check: a wrong REVERSE
    # mirrors every path measurement by 180 deg, which would wreck autosteer, so the
    # disagreement frames must sit at the EDGES of a real manoeuvre and not in normal driving.
    $vSlow = 0.0; $vCrawl = 0.0
    for ($k = 0; $k -lt $n; $k++) { if ($d.v_mps[$k] -lt 1.0) { $vSlow++ }; if ($d.v_mps[$k] -lt 0.3) { $vCrawl++ } }
    '   speed profile: < 1.0 m/s (direction logic IDLE) {0:N1} %   < 0.3 m/s (crawl) {1:N1} %' -f `
        (100.0 * $vSlow / $n), (100.0 * $vCrawl / $n)
    foreach ($variant in @(@('BASE', $base.flag), @('FIX ', $fix.flag))) {
        $vname = $variant[0]; $fl = $variant[1]
        $runs = New-Object System.Collections.Generic.List[object]
        $k = 0
        while ($k -lt $n) {
            if ($fl[$k] -eq 1 -and $truth[$k] -eq 0) {
                $s = $k
                while ($k -lt $n -and $fl[$k] -eq 1 -and $truth[$k] -eq 0) { $k++ }
                $runs.Add(@($s, ($k - 1)))
            } else { $k++ }
        }
        if ($runs.Count -eq 0) { '   {0}: no false reversals' -f $vname; continue }
        '   {0}: FALSE-reverse runs (flag=1, truth=0):' -f $vname
        foreach ($r in $runs) {
            $ds = 'NO truth segment in this log'
            $best = 1.0e9
            foreach ($sg in $segs) {
                $d1 = [math]::Abs($d.t[$r[0]] - $d.t[$sg[0]]) / 1000.0
                $d2 = [math]::Abs($d.t[$r[0]] - $d.t[$sg[1]]) / 1000.0
                if ($d1 -lt $best) { $best = $d1 }
                if ($d2 -lt $best) { $best = $d2 }
            }
            if ($best -lt 1.0e8) { $ds = '{0:N1}s from the nearest truth segment' -f $best }
            $vv = @($d.v_mps[$r[0]..$r[1]])
            '      t={0,6:N1}s  dur {1,4:N1}s  v p50 {2:N2} m/s  -> {3}' -f `
                ($d.t[$r[0]] / 1000.0), (($d.t[$r[1]] - $d.t[$r[0]]) / 1000.0), (Pct $vv 0.5), $ds
        }
    }



}

