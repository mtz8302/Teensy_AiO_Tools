param([string]$Match = '2026-10-05', [double]$SdIn = 0.8, [double]$PsdIn = 1.5, [double]$SdOut = 2.0, [double]$PsdOut = 3.0, [double]$BdTol = 5.0, [double]$MaxRoll = 30.0)
# =================================================================================
# _qgate.ps1 - SCHLANKER Leser (2026-10-05): liest nur die Gate-Spalten direkt aus dem
# Log statt ueber HrLog.ps1 (das ALLE ~100 Spalten je Zeile mit TryParse+Culture parst,
# ~90k Aufrufe -> 60+ s pro Log, Timeout). Hier ~7 Spalten -> Sekunden.
# Beantwortet die Entscheidungsfrage: wie oft waere das LIVE-Gate offen, und wie sehen
# die Verteilungen der Qualitaetsparameter aus?
# =================================================================================
$cols = @('att_hdg_deg', 'uni_hdgsd', 'uni_ptchsd', 'baseline_dev_pct', 'roll_deg', 'fixQ', 'psi_deg', 'cog_deg', 'az_out')
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function Num($s) { $v = 0.0; if ([double]::TryParse($s, $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function P($l, [double]$p) { if ($l.Count -eq 0) { return [double]::NaN }; $a = [double[]]$l.ToArray(); [Array]::Sort($a); $i = [int][math]::Floor($p * ($a.Count - 1)); return $a[$i] }
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $txt = [IO.File]::ReadAllText($f.FullName); $L = $txt -split '<\\r><\\n>'
    $hdr = $null; $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($l in $L) {
        if ($l.StartsWith('HR_HDR,')) { $hdr = $l.Split(','); continue }
        if ($l.StartsWith('HR,')) { $rows.Add($l.Split(',')) }
    }
    if ($null -eq $hdr) { "no HR_HDR"; continue }
    $ix = @{}; for ($c = 1; $c -lt $hdr.Count; $c++) { if ($cols -contains $hdr[$c]) { $ix[$hdr[$c]] = $c } }
    $iAtt = $ix['att_hdg_deg']; $iSd = $ix['uni_hdgsd']; $iPsd = $ix['uni_ptchsd']; $iBd = $ix['baseline_dev_pct']
    $iRl = $ix['roll_deg']; $iFq = $ix['fixQ']; $iPsi = $ix['psi_deg']; $iCog = $ix['cog_deg']; $iAz = $ix['az_out']
    $lSd = New-Object System.Collections.Generic.List[double]; $lPsd = New-Object System.Collections.Generic.List[double]
    $lRoll = New-Object System.Collections.Generic.List[double]; $lDev = New-Object System.Collections.Generic.List[double]
    $n = 0; $nAtt = 0; $nSd = 0; $nPsd = 0; $nBd = 0; $nFq = 0; $nBoth = 0; $nRollBad = 0; $nKnown = 0
    foreach ($r in $rows) {
        if ($r.Count -ne $hdr.Count) { continue }
        $n++
        $att = Num $r[$iAtt]; $sd = Num $r[$iSd]; $psd = Num $r[$iPsd]; $bd = Num $r[$iBd]
        $rl = Num $r[$iRl]; $fq = Num $r[$iFq]
        if ($att -gt 0.001) { $nAtt++ } else { continue }
        if ($sd -eq $sd) { $lSd.Add($sd); $nKnown++ } ; if ($psd -eq $psd) { $lPsd.Add($psd) }
        if ($rl -eq $rl) { $lRoll.Add($rl) } ; if ($bd -eq $bd) { $lDev.Add($bd) }
        if ($sd -le $SdIn) { $nSd++ }
        if ($psd -le $PsdIn) { $nPsd++ }
        if (($sd -le $SdIn) -and ($psd -le $PsdIn)) { $nBoth++ }
        if (($bd -eq $bd) -and ([math]::Abs($bd) -le $BdTol)) { $nBd++ }
        if ($fq -ge 4) { $nFq++ }
        if (($rl -eq $rl) -and ([math]::Abs($rl) -gt $MaxRoll)) { $nRollBad++ }
    }
    $sw.Stop()
    ''; '==== {0}   (n={1}, gelesen in {2:N1} s)' -f $f.Name, $n, ($sw.ElapsedMilliseconds / 1000.0)
    if ($nAtt -eq 0) { '   keine Dual-Heading-Frames'; continue }
    '   Frames mit Empfaenger-Heading            : {0,5} ({1,5:N1}% von n)' -f $nAtt, (100.0 * $nAtt / [math]::Max(1, $n))
    '   uni_hdgsd   p10 {0,5:N2}  p50 {1,5:N2}  p90 {2,5:N2}   <= {3:N2} Grad: {4,5:N1}%' -f (P $lSd 0.1), (P $lSd 0.5), (P $lSd 0.9), $SdIn, (100.0 * $nSd / $nAtt)
    '   uni_ptchsd  p10 {0,5:N2}  p50 {1,5:N2}  p90 {2,5:N2}   <= {3:N2} Grad: {4,5:N1}%' -f (P $lPsd 0.1), (P $lPsd 0.5), (P $lPsd 0.9), $PsdIn, (100.0 * $nPsd / $nAtt)
    '   baseline_dev_pct       p50 {0,5:N2}  p90 {1,5:N2}      |dev| <= {2:N1}%: {3,5:N1}%' -f (P $lDev 0.5), (P $lDev 0.9), $BdTol, (100.0 * $nBd / $nAtt)
    '   roll_deg               p50 {0,5:N2}  p90 {1,5:N2}      |roll| > {2:N0} Grad: {3,5:N1}%' -f (P $lRoll 0.5), (P $lRoll 0.9), $MaxRoll, (100.0 * $nRollBad / $nAtt)
    '   fixQ >= 4                                : {0,5:N1}%' -f (100.0 * $nFq / $nAtt)
    '   ==> GATE OFFEN (sd UND psd UND dev UND roll UND fixQ): {0,5:N1}%   [nur sd+psd: {1,5:N1}%]' -f (100.0 * $nBoth / $nAtt), (100.0 * $nBoth / $nAtt)
}
