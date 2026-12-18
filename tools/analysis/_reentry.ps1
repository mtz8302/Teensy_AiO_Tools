param([string]$Match = '2026-10-05 18', [double]$SdIn = 0.8, [double]$PsdIn = 1.5, [double]$BdTol = 5.0, [int]$Show = 6)
# =================================================================================
# _reentry.ps1 (2026-10-05) - Messung fuer den HARTEN Rampen-Start (Betreiber-Wunsch).
#  (1) Laengen der "guten Laeufe": wie kurz sind die gefaehrlichen Wiedereintritts-Bursts?
#      -> daraus reentryGoodFrames.
#  (2) Wiedereintritts-Episoden (schlecht -> gut): wie entwickelt sich die Qualitaet in
#      den ersten Epochen, und wie weit weicht das Empfaenger-Heading von der PROJEKTION
#      ab (travel = Richtung der Fahrt aus Positionen)? Grosse Abweichung = in dem Moment
#      ist die Projektion der bessere Schaetzer -> Kriterium (b).
# Kriterium (RTK-frei): qf in {4,5} & uni_hdgsd<=0,8 & uni_ptchsd<=1,5 & |baseline_dev|<=5%.
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s, $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function W180([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function P($l, [double]$p) { if ($l.Count -eq 0) { return [double]::NaN }; $a = [double[]]$l.ToArray(); [Array]::Sort($a); return $a[[int][math]::Floor($p * ($a.Count - 1))] }
foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName); $hdr = $null
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($l in ($txt -split '<\\r><\\n>')) {
        if ($l.StartsWith('HR_HDR,')) { $hdr = $l.Split(','); continue }
        if ($l.StartsWith('HR,')) { $rows.Add($l.Split(',')) }
    }
    if ($null -eq $hdr) { "$($f.Name): no HR_HDR"; continue }
    $ix = @{}; for ($c = 1; $c -lt $hdr.Count; $c++) { $ix[$hdr[$c].Trim()] = $c }
    $n = $rows.Count
    $at = New-Object double[] $n; $tr = New-Object double[] $n; $sd = New-Object double[] $n; $ps = New-Object double[] $n
    $bd = New-Object double[] $n; $qf = New-Object double[] $n; $gd = New-Object bool[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]; if ($r.Count -ne $hdr.Count) { continue }
        $at[$i] = Num $r[$ix['att_hdg_deg']]; $tr[$i] = Num $r[$ix['travel']]; $sd[$i] = Num $r[$ix['uni_hdgsd']]
        $ps[$i] = Num $r[$ix['uni_ptchsd']]; $bd[$i] = Num $r[$ix['baseline_dev_pct']]; $qf[$i] = Num $r[$ix['qf']]
        $gd[$i] = ($at[$i] -gt 0.001) -and (($qf[$i] -eq 4) -or ($qf[$i] -eq 5)) -and ($sd[$i] -le $SdIn) -and ($ps[$i] -le $PsdIn) -and (($bd[$i] -ne $bd[$i]) -or ([math]::Abs($bd[$i]) -le $BdTol))
    }
    $ok = New-Object System.Collections.Generic.List[double]
    for ($i = 0; $i -lt $n; $i++) { if ($gd[$i] -and $at[$i] -eq $at[$i] -and $tr[$i] -eq $tr[$i]) { $ok.Add((W180 ($at[$i] - $tr[$i]))) } }
    $offRef = (P $ok 0.5); $nGood = 0
    for ($i = 0; $i -lt $n; $i++) { if ($gd[$i]) { $nGood++ } }

    # ---- (1) gute Laeufe ----
    $lens = New-Object System.Collections.Generic.List[double]
    $rr = 0
    for ($i = 0; $i -lt $n; $i++) {
        if ($gd[$i]) { $rr++ } else { if ($rr -gt 0) { $lens.Add($rr) }; $rr = 0 }
    }
    if ($rr -gt 0) { $lens.Add($rr) }
    $c3 = 0; $c5 = 0; $c10 = 0
    foreach ($x in $lens) { if ($x -lt 3) { $c3++ }; if ($x -lt 5) { $c5++ }; if ($x -lt 10) { $c10++ } }
    # ---- (2) Wiedereintritts-Episoden (schlecht -> gut) ----
    $ep = New-Object System.Collections.Generic.List[object]
    $bad = 0
    for ($i = 1; $i -lt $n; $i++) {
        if ($gd[$i]) { if (-not $gd[$i - 1]) { $ep.Add([pscustomobject]@{ i = $i; bad = $bad }) }; $bad = 0 } else { $bad++ }
    }
    ''; '================ {0}  (n={1}, gut={2} ({3:N0}%), Offset att-travel p50 = {4:N1} Grad)' -f $f.Name, $n, $nGood, (100.0 * $nGood / [math]::Max(1, $n)), $offRef
    '   gute LAEUFE: {0}   Laenge in Epochen: p10 {1:N0}  p50 {2:N0}  p90 {3:N0}  max {4:N0}' -f $lens.Count, (P $lens 0.1), (P $lens 0.5), (P $lens 0.9), (P $lens 1.0)
    '   davon kuerzer als 3 Epochen (0,3 s): {0}   < 5 (0,5 s): {1}   < 10 (1,0 s): {2}' -f $c3, $c5, $c10
    '   WIEDEREINTRITTE: {0}   (d = Abweichung Empfaenger-Heading gegen die Projektion/Fahrtrichtung, Grad)' -f $ep.Count
    '   {0,5} {1,8} {2,9} {3,8} {4,8} {5,8} {6,8} {7,9} {8,9} {9,7}' -f 'i0', 'bad_s', 'd@i0', 'd+1', 'd+2', 'd+3', 'd+4', 'sd@+5', 'bd@+5', 'qf@+5'
    $shown = 0
    foreach ($e in $ep) {
        if ($shown -ge $Show) { break }; $shown++
        $i0 = $e.i; $ds = @()
        for ($k = 0; $k -le 4; $k++) {
            $j = $i0 + $k
            if ($j -ge $n -or $at[$j] -ne $at[$j] -or $tr[$j] -ne $tr[$j]) { $ds += [double]::NaN } else { $ds += (W180 ($at[$j] - $tr[$j] - $offRef)) }
        }
        $j5 = $i0 + 5; if ($j5 -ge $n) { $j5 = $n - 1 }
        '   {0,5} {1,8:N1} {2,9:N1} {3,8:N1} {4,8:N1} {5,8:N1} {6,8:N1} {7,9:N1} {8,9:N1} {9,7:N0}' -f $i0, ($e.bad / 10.0), $ds[0], $ds[1], $ds[2], $ds[3], $ds[4], $sd[$j5], $bd[$j5], $qf[$j5]
    }
}
