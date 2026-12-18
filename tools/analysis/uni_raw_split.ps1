param([string]$Filter = '2026-10-03*', [switch]$Quiet)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# THE RECEIVER'S OWN OPINION - raw UNIHEADINGA dumps split by postype.
#
# HeadingMonitor dumps the newest raw UNIHEADINGA line ("UNI RAW: ..."), so the
# postype field IS in the logs - although the parser DISCARDS it (GNSSProcessor.cpp
# case 0 keeps only "solstat != INSUFFICIENT_OBS", case 1 is not handled at all).
# postype is the receiver's own ambiguity status for the ATTITUDE:
#   NARROW_INT              = fixed, centimetre -> trustworthy
#   NARROW_FLOAT / L1_FLOAT = ambiguity NOT fixed -> the baseline length genuinely wanders
#   NONE                    = no solution (solstat INSUFFICIENT_OBS, length 0)
# Every dump is paired with the next HR row, printing
#   solstat/postype/length/hdgstddev/#SVs   vs   the HR row's baseline_m, dev%, rej, qf
# and then bins the dumps by postype. Two questions get answered:
#   (1) does the baseline LENGTH wander exactly when postype is FLOAT (is the length
#       test a valid degradation detector at all)?
#   (2) are there NARROW_INT frames with a CORRECT length that were REJECTED anyway
#       (then the learned reference, not the receiver, is the culprit)?
#   .\uni_raw_split.ps1 -Filter '2026-10-03*'
#   .\uni_raw_split.ps1 -Filter '2026-10-02 16-2*'
# ---------------------------------------------------------------------------------
function IsRej($r) { return -not ([string]::IsNullOrEmpty($r) -or $r -eq 'none') }
function UniPayload([string]$l) {
    $p = $l.IndexOf(';'); if ($p -lt 0) { return $null }
    $s = $l.Substring($p + 1)
    $a = $s.IndexOf('*'); if ($a -ge 0) { $s = $s.Substring(0, $a) }
    return ($s -split ',')
}

foreach ($f in (Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = Read-HrLog $f.FullName
    $txt = [IO.File]::ReadAllText($f.FullName)
    if ($txt.IndexOf('UNI RAW') -lt 0) { continue }
    $idx = @{}; for ($k = 0; $k -lt $d.n; $k++) { $idx[[int]$d.t[$k]] = $k }
    $L = $txt -split '<\\r><\\n>'
    $rows = New-Object System.Collections.Generic.List[object]
    $pend = $null
    foreach ($l in $L) {
        if ($l.StartsWith('UNI RAW:')) { $pend = $l; continue }
        if ($l.StartsWith('HR,') -and $null -ne $pend) {
            $h = $l.Split(',')
            $tm = 0; [void][int]::TryParse($h[1], [ref]$tm)
            $pl = UniPayload $pend
            if ($null -ne $pl -and $pl.Count -ge 8) {
                $k2 = if ($idx.ContainsKey($tm)) { $idx[$tm] } else { -1 }
                $rows.Add([pscustomobject]@{
                    tms = $tm
                    sol = $pl[0]; post = $pl[1]
                    len = [double]$pl[2]; hdg = [double]$pl[3]; pit = [double]$pl[4]
                    hsd = [double]$pl[6]; psd = [double]$pl[7]
                    nsv = if ($pl.Count -gt 9) { $pl[9] } else { '?' }
                    nsoln = if ($pl.Count -gt 10) { $pl[10] } else { '?' }
                    nobs = if ($pl.Count -gt 11) { $pl[11] } else { '?' }
                    k = $k2
                    bm = if ($k2 -ge 0) { $d.baseline_m[$k2] } else { [double]::NaN }
                    dev = if ($k2 -ge 0 -and $null -ne $d.baseline_dev_pct) { $d.baseline_dev_pct[$k2] } else { [double]::NaN }
                    rej = if ($k2 -ge 0) { $d.str.rej[$k2] } else { '' }
                    qf = if ($k2 -ge 0) { $d.qf[$k2] } else { -1 }
                })
            }
            $pend = $null
        }
    }
    if ($rows.Count -eq 0) { continue }
    '===== {0}   ({1} raw dumps, {2} frames)' -f $f.Name, $rows.Count, $d.n
    '  {0,9} {1,-15} {2,-12} {3,8} {4,9} {5,9} {6,4} {7,5} {8,4} | {9,8} {10,7} {11,-9} {12,2} {13,9}' -f `
        't_ms', 'solstat', 'postype', 'len_m', 'hdgSD', 'ptchSD', 'SV', 'soln', 'obs', 'HR base', 'dev%', 'rej', 'qf', 'len-med'
    $med = Pct @($d.baseline_m | Where-Object { $_ -gt 0.01 }) 0.5
    foreach ($r in $rows) {
        '  {0,9} {1,-15} {2,-12} {3,8:N4} {4,9:N2} {5,9:N1} {6,4} {7,5} {8,4} | {9,8:N4} {10,7:N1} {11,-9} {12,2} {13,9:N4}' -f `
            $r.tms, $r.sol, $r.post, $r.len, $r.hsd, $r.psd, $r.nsv, $r.nsoln, $r.nobs, $r.bm, $r.dev, $r.rej, $r.qf, ($r.len - $med)
    }
    ''
    '  A) binning by the RECEIVER''s postype.  |len-med| = how far the logged length was from the'
    '  log''s own median length; the learned reference came out of the FIRST frames of the run:'
    '  {0,-14} {1,5} {2,9} {3,10} {4,9} {5,9} {6,6} {7,7}' -f 'postype', 'n', 'len p50', '|len-med|p50', 'hdgSD p50', 'hdgSD max', 'rej', 'qf p50'
    foreach ($g in ($rows | Group-Object post)) {
        $a = @($g.Group)
        $dl = @($a | ForEach-Object { [math]::Abs($_.len - $med) })
        $hs = @($a | ForEach-Object { $_.hsd })
        $nr = @($a | Where-Object { (IsRej $_.rej) }).Count
        '  {0,-14} {1,5} {2,9:N3} {3,10:N3} {4,9:N2} {5,9:N2} {6,6} {7,7:N1}' -f `
            $g.Name, $a.Count, (Pct @($a | ForEach-Object { $_.len }) 0.5), (Pct $dl 0.5), (Pct $hs 0.5), (Pct $hs 0.99), $nr, (Pct @($a | ForEach-Object { $_.qf }) 0.5)
    }
    ''
    '  B) hdgstddev (UNIHEADINGA field 7) of THESE dumps, in bands - all logged frames follow in B2:'
    '  {0,-10} {1,5} {2,9} {3,10} {4,6} {5,-24}' -f 'hdgSD', 'n', 'len p50', '|len-med|p50', 'rej', 'postype mix'
    $bands = @(
        @{n = '0 (none)'; lo = -1.0; hi = 0.0 },
        @{n = '0-0.5'; lo = 0.0; hi = 0.5 },
        @{n = '0.5-1.0'; lo = 0.5; hi = 1.0 },
        @{n = '1.0-2.5'; lo = 1.0; hi = 2.5 },
        @{n = '2.5-20'; lo = 2.5; hi = 20.0 },
        @{n = '>20'; lo = 20.0; hi = 1.0e9 }
    )
    foreach ($b in $bands) {
        $a = @($rows | Where-Object { $_.hsd -gt $b.lo -and $_.hsd -le $b.hi })
        if ($a.Count -eq 0) { continue }
        $dl = @($a | ForEach-Object { [math]::Abs($_.len - $med) })
        $mix = (($a | Group-Object post | Sort-Object Count -Descending | ForEach-Object { '{0}:{1}' -f $_.Name, $_.Count }) -join ' ')
        if ($mix.Length -gt 24) { $mix = $mix.Substring(0, 24) }
        $nr = @($a | Where-Object { (IsRej $_.rej) }).Count
        '  {0,-10} {1,5} {2,9:N3} {3,10:N3} {4,6} {5,-24}' -f $b.n, $a.Count, (Pct @($a | ForEach-Object { $_.len }) 0.5), (Pct $dl 0.5), $nr, $mix
    }
    $ni = @($rows | Where-Object { $_.post -eq 'NARROW_INT' })
    if ($ni.Count -gt 0) {
        $bad = @($ni | Where-Object { (IsRej $_.rej) })
        ''
        '  NARROW_INT = the receiver says FIXED.  {0} of {1} NARROW_INT dumps were REJECTED, their' -f $bad.Count, $ni.Count
        '  lengths are {0}' -f (($ni | ForEach-Object { '{0:N3}' -f $_.len }) -join ' ')
        '  (median logged length of this log {0:N4} m; len-median {1:N3} m)' -f $med, (Pct @($ni | ForEach-Object { $_.len - $med }) 0.5)
        if ($bad.Count -gt 0) {
            '  their hdgSD: {0}   <- receiver''s own sigma on the frames the bridge discarded' -f (($bad | ForEach-Object { '{0:N2}' -f $_.hsd }) -join ' ')
        }
    }

    # ---- B2: uni_hdgsd over ALL frames of the log (not only the raw-dump epochs) ----
    # The raw dumps are a heartbeat subset. The decisive question: does the receiver's
    # OWN heading sigma separate the frames the bridge threw away from the ones it kept
    # - and does a high sigma really mean a noisy heading?
    if ($null -ne $d.uni_hdgsd) {
        $fr = @()
        for ($k = 1; $k -lt $d.n; $k++) {
            $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
            $st = [double]::NaN
            if ($dt -ge 0.05 -and $dt -le 0.15 -and $d.v_mps[$k] -gt 0.3 -and $d.qf[$k] -eq 4) {
                $st = [math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1]))) / $dt
            }
            $fr += [pscustomobject]@{ hsd = $d.uni_hdgsd[$k]; rej = $d.str.rej[$k]; step = $st }
        }
        ''
        '  B2) uni_hdgsd (HR column, ALL {0} frames) x bridge decision.  |dAtt| = ACTUAL heading' -f $d.n
        '      change of that frame in deg/s (qf 4, v > 0.3 m/s) - the truth to check against:'
        '  {0,-10} {1,6} {2,10} {3,9} {4,9} {5,10} {6,10} {7,7}' -f 'hdgSD', 'n', 'rej baseLen', 'rej other', 'kept', '|dAtt| p50', '|dAtt| p90', '>5dps %'
        foreach ($b in $bands) {
            $a = @($fr | Where-Object { $_.hsd -gt $b.lo -and $_.hsd -le $b.hi })
            if ($a.Count -eq 0) { continue }
            $rb = @($a | Where-Object { $_.rej -eq 'baseLen' }).Count
            $ro = @($a | Where-Object { (IsRej $_.rej) -and $_.rej -ne 'baseLen' }).Count
            $ke = @($a | Where-Object { (-not (IsRej $_.rej)) }).Count
            $sp = @($a | Where-Object { -not [double]::IsNaN($_.step) } | ForEach-Object { $_.step })
            $sh = @($sp | Where-Object { $_ -gt 5.0 }).Count
            '  {0,-10} {1,6} {2,10} {3,9} {4,9} {5,10} {6,10} {7,7:N1}' -f $b.n, $a.Count, $rb, $ro, $ke, (Pct $sp 0.5), (Pct $sp 0.9), (100.0 * $sh / [math]::Max(1, $sp.Count))
        }
        $rbn = @($fr | Where-Object { $_.rej -eq 'baseLen' })
        if ($rbn.Count -gt 0) {
            $rbnGood = @($rbn | Where-Object { $_.hsd -gt 0 -and $_.hsd -le 1.0 })
            $stepR = @($rbn | Where-Object { -not [double]::IsNaN($_.step) } | ForEach-Object { $_.step })
            $stepK = @($fr | Where-Object { (-not (IsRej $_.rej)) -and -not [double]::IsNaN($_.step) } | ForEach-Object { $_.step })
            ''
            '  B3) {0} frames rejected as baseLen; hdgSD <= 1.0 ("receiver says GOOD") on {1} of them.' -f $rbn.Count, $rbnGood.Count
            '      Actual |dAtt| p50/p90 of the DISCARDED frames: {0:N3} / {1:N3} deg/s' -f (Pct $stepR 0.5), (Pct $stepR 0.9)
            '      ... of the KEPT frames: {0:N3} / {1:N3} deg/s  ->  {2}' -f (Pct $stepK 0.5), (Pct $stepK 0.9), `
                $(if ((Pct $stepR 0.5) -gt (Pct $stepK 0.5) * 1.5) { 'the discarded frames WERE the noisy ones' } else { 'discarding them cost GOOD frames, not noise' })
            $badKept = @($fr | Where-Object { (-not (IsRej $_.rej)) -and $_.hsd -ge 2.5 })
            if ($badKept.Count -gt 0) {
                '  B4) {0} frames were KEPT although hdgSD >= 2.5 (receiver says BAD) -> hdgSD alone is' -f $badKept.Count
                '      NOT a sufficient reject criterion here; it only marks the epoch degraded in the output gate.'
            }
        }
    }
    ''
}