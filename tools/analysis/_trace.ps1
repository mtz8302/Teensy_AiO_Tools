param([string]$Match = '2026-10-05 18', [string]$At = '314,403,195', [int]$Span = 3)
# =================================================================================
# _trace.ps1 (2026-10-05 abends) - beantwortet zwei Fragen des Betreibers:
# (A) Q3: oeffnen die Qualitaetsparameter das Gate auch OHNE RTK? -> Aufteilung der
#     Attitude-Qualitaet (uni_hdgsd, uni_ptchsd, baseline_dev_pct, qf) nach fixQ>=4
#     und fixQ<4. "Relative Geometrie kann auch ohne RTK stimmen, nur die absolute nicht."
# (B) Q4: sind die Spruenge einzelne Spikes oder ein Schwingen, und was sagt die
#     Projektion (die den Lenkwinkel beruecksichtigt) in genau dem Moment? -> Fenster
#     um die uebergebenen Frame-Indizes mit allen beteiligten Groessen.
# Schlanker Leser (nur die noetigen Spalten) -> Sekunden.
# =================================================================================
$mm = 111320.0
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s, $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function P($l, [double]$p) { if ($l.Count -eq 0) { return [double]::NaN }; $a = [double[]]$l.ToArray(); [Array]::Sort($a); return $a[[int][math]::Floor($p * ($a.Count - 1))] }
$want = @(); foreach ($x in ($At -split ',')) { $want += [int]$x }
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-05*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName); $hdr = $null
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($l in ($txt -split '<\\r><\\n>')) {
        if ($l.StartsWith('HR_HDR,')) { $hdr = $l.Split(','); continue }
        if ($l.StartsWith('HR,')) { $rows.Add($l.Split(',')) }
    }
    if ($null -eq $hdr) { "$($f.Name): no HR_HDR - mit tools\analysis\HrLog.ps1 lesen"; continue }
    $ix = @{}; for ($c = 1; $c -lt $hdr.Count; $c++) { $ix[$hdr[$c].Trim()] = $c }
    function Col($r, $nm) { if ($null -eq $ix[$nm]) { return [double]::NaN }; return (Num $r[$ix[$nm]]) }
    $lA = New-Object System.Collections.Generic.List[double]; $lB = New-Object System.Collections.Generic.List[double]
    $lAp = New-Object System.Collections.Generic.List[double]; $lBp = New-Object System.Collections.Generic.List[double]
    $lAd = New-Object System.Collections.Generic.List[double]; $lBd = New-Object System.Collections.Generic.List[double]
    $qB = @{}; $nA = 0; $nB = 0
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]; if ($r.Count -ne $hdr.Count) { continue }
        $at = Col $r 'att_hdg_deg'; if (-not ($at -gt 0.001)) { continue }
        $fq = Col $r 'fixQ'; $sd = Col $r 'uni_hdgsd'; $ps = Col $r 'uni_ptchsd'; $bd = Col $r 'baseline_dev_pct'; $qf = Col $r 'qf'
        if ($fq -ge 4) { $nA++; if ($sd -eq $sd) { $lA.Add($sd) }; if ($ps -eq $ps) { $lAp.Add($ps) }; if ($bd -eq $bd) { $lAd.Add($bd) } }
        else {
            $nB++; if ($sd -eq $sd) { $lB.Add($sd) }; if ($ps -eq $ps) { $lBp.Add($ps) }; if ($bd -eq $bd) { $lBd.Add($bd) }
            $k = [string]$qf; if ($qB.ContainsKey($k)) { $qB[$k]++ } else { $qB[$k] = 1 }
        }
    }
    ''; '================ {0}  (Frames mit Heading: fixQ>=4: {1}, fixQ<4: {2})' -f $f.Name, $nA, $nB
    '   fixQ>=4   uni_hdgsd p50 {0,6:N2}  uni_ptchsd p50 {1,6:N2}  baseline_dev p50 {2,6:N2}' -f (P $lA 0.5), (P $lAp 0.5), (P $lAd 0.5)
    '   fixQ< 4   uni_hdgsd p50 {0,6:N2}  uni_ptchsd p50 {1,6:N2}  baseline_dev p50 {2,6:N2}' -f (P $lB 0.5), (P $lBp 0.5), (P $lBd 0.5)
    if ($nB -gt 0) {
        '   fixQ< 4: heading-Qualitaet qf  ' + (($qB.GetEnumerator() | Sort-Object Name | ForEach-Object { 'qf={0}: {1:N0}%' -f $_.Key, (100.0 * $_.Value / $nB) }) -join '   ')
        $s1 = 0; $s2 = 0; foreach ($x in $lB) { if ($x -le 0.8) { $s1++ } }; foreach ($x in $lBp) { if ($x -le 1.5) { $s2++ } }
        '   fixQ< 4: sd<=0,8 in {0:N0}%   psd<=1,5 in {1:N0}%  -> dort koennte das Gate oeffnen' -f (100.0 * $s1 / [math]::Max(1, $lB.Count)), (100.0 * $s2 / [math]::Max(1, $lBp.Count))
    }

    # ---- (B) Fenster um die uebergebenen Indizes ----
    foreach ($i0 in $want) {
        if ($i0 -lt $Span -or $i0 -ge $rows.Count) { continue }
        ''; '   ---- Fenster um Frame {0} (dPos = gesendete Position gegen Vorframe) ----' -f $i0
        '   {0,5} {1,6} {2,7} {3,7} {4,7} {5,7} {6,7} {7,8} {8,8} {9,8} {10,8} {11}' -f 'i', 'v', 'att', 'psi', 'az_out', 'rollR', 'rollB', 'dPos_m', 'projAl_m', 'projCt_m', 'yr_deg/s', 'src/state'
        for ($i = $i0 - $Span; $i -le $i0 + $Span; $i++) {
            $r = $rows[$i]; $rk = $rows[$i - 1]
            if ($r.Count -ne $hdr.Count -or $rk.Count -ne $hdr.Count) { continue }
            $pla = Col $r 'pub_lat'; $plo = Col $r 'pub_lon'; $pla0 = Col $rk 'pub_lat'; $plo0 = Col $rk 'pub_lon'
            $dpos = [double]::NaN
            if ($pla -eq $pla -and $pla0 -eq $pla0 -and (([math]::Abs($pla) + [math]::Abs($pla0)) -gt 1.0)) {
                $cl = [math]::Cos($pla * [math]::PI / 180.0)
                $dpos = [math]::Sqrt(((($plo - $plo0) * $mm * $cl) * (($plo - $plo0) * $mm * $cl)) + ((($pla - $pla0) * $mm) * (($pla - $pla0) * $mm)))
            }
            '   {0,5} {1,6:N1} {2,7:N1} {3,7:N1} {4,7:N1} {5,7:N1} {6,7:N1} {7,8:N3} {8,8:N2} {9,8:N2} {10,8:N1} {11} {12}' -f `
                $i, (Col $r 'v_mps'), (Col $r 'att_hdg_deg'), (Col $r 'psi_deg'), (Col $r 'az_out'), (Col $r 'roll_deg'), (Col $r 'roll_bridge_deg'), `
                $dpos, (Col $r 'proj_along_m'), (Col $r 'proj_ctk_m'), (Col $r 'yr'), $r[$ix['src']], $r[$ix['state']]
        }
    }
}
