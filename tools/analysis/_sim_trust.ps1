# _sim_trust.ps1 - (c) Trust-Praedikat ROC + (d) Offset-Diagnose aus den Logs.
# Wahrheit: die FAHRTRICHTUNG (travel, col 62) - positionabgeleitet, unabhaengig von der
# Dual-Lage. errAtt = |wrap(att - travel - off)| mit off = Median des Logs (selbstkalibriert,
# damit der feste Montageversatz herausfaellt).
#   falsche ANNAHME (FA) = Praedikat sagt "gut", obwohl errAtt > 2 Grad  (schlechte Lage durch)
#   falsche ABLEHNUNG (FR) = Praedikat sagt "schlecht", obwohl errAtt <= 0.5 Grad (gute weg)
param([string]$Filter = '2026-10-1*')
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Mean($l) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; $s = 0.0; foreach ($x in $a) { $s += $x }; return $s / $a.Count }
$preds = @(
    @('att_q=1', 'AQ'),
    @('sd<=0,5', 'SD05'),
    @('sd<=0,75', 'SD075'),
    @('sd<=1,0', 'SD10'),
    @('sd<=1,5', 'SD15'),
    @('sd<=1,0 + |bdev|<=5', 'SD10B5'),
    @('sd<=1,0 + |bdev|<=10', 'SD10B10'),
    @('sd<=1,0 + |bdev|<=10 + nicht eingefroren', 'SD10B10F')
)
'### (d) Offset je Log  (R = Median wrap(att - travel), gerade+sauber) ###'
foreach ($f in @(Get-ChildItem -File -Filter $Filter | Sort-Object Name)) {
    $t = New-Object System.Collections.Generic.List[double]; $v3 = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]; $tr = New-Object System.Collections.Generic.List[double]
    $aq = New-Object System.Collections.Generic.List[double]; $sd = New-Object System.Collections.Generic.List[double]
    $bd = New-Object System.Collections.Generic.List[double]; $wh = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $t.Add((N $p[0])); $v3.Add((N $p[3])); $at.Add((N $p[5])); $tr.Add((N $p[62]))
        $aq.Add((N $p[91])); $sd.Add((N $p[89])); $bd.Add((N $p[25])); $wh.Add((N $p[10]))
    }
    $n = $t.Count; if ($n -lt 100) { continue }
    '  {0}' -f $f.Name
    # --- (d) ---
    $r1 = New-Object System.Collections.Generic.List[double]; $r2 = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $n; $i++) {
        if (($v3[$i] -ne $v3[$i]) -or ($v3[$i] -lt 0.8)) { continue }
        if (($aq[$i] -ne 1) -or ($sd[$i] -le 0.05) -or ($sd[$i] -gt 1.0)) { continue }
        if (($at[$i] -ne $at[$i]) -or ($tr[$i] -ne $tr[$i])) { continue }
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0; if (($dt -le 0.005) -or ($dt -gt 0.5)) { continue }
        if (([math]::Abs((W ($at[$i] - $at[$i - 1])))) / $dt -gt 3.0) { continue }
        $x = (W ($at[$i] - $tr[$i]))
        if ($i -lt ($n / 2)) { $r1.Add($x) } else { $r2.Add($x) }
    }
    $all = New-Object System.Collections.Generic.List[double]; foreach ($x in $r1) { $all.Add($x) }; foreach ($x in $r2) { $all.Add($x) }
    if ($all.Count -gt 20) {
        '     R p50 {0,7:N2}  p10 {1,7:N2}  p90 {2,7:N2}  (n={3})   |   1. Haelfte {4,7:N2}   2. Haelfte {5,7:N2}   -> Drift {6,7:N2} Grad' -f `
            (Pk $all 0.5), (Pk $all 0.1), (Pk $all 0.9), $all.Count, (Pk $r1 0.5), (Pk $r2 0.5), ((Pk $r2 0.5) - (Pk $r1 0.5))
    } else { '     (zu wenig gerade/saubere Epochen)' }

    # --- (c) ---
    $off = Pk $all 0.5
    '     (c) Trust-Praedikat:  %benutzt | FA (schlecht durch) | FR (gut weggeworfen) | mittlerer Fehler der benutzten'
    foreach ($pr in $preds) {
        $na = 0; $nm = 0; $fa = 0; $fr = 0; $esum = 0.0
        for ($i = 1; $i -lt $n; $i++) {
            if (($v3[$i] -ne $v3[$i]) -or ($v3[$i] -lt 0.3)) { continue }
            if (($at[$i] -ne $at[$i]) -or ($tr[$i] -ne $tr[$i])) { continue }
            $err = [math]::Abs((W ((W ($at[$i] - $tr[$i])) - $off)))
            if ($err -gt 90) { continue }
            $nm++
            $sdv = $sd[$i]; $bdev = $bd[$i]; $aqv = $aq[$i]
            $ok = $false
            switch ($pr[1]) {
                'AQ' { $ok = ($aqv -eq 1) }
                'SD05' { $ok = ($sdv -gt 0.05) -and ($sdv -le 0.5) }
                'SD075' { $ok = ($sdv -gt 0.05) -and ($sdv -le 0.75) }
                'SD10' { $ok = ($sdv -gt 0.05) -and ($sdv -le 1.0) }
                'SD15' { $ok = ($sdv -gt 0.05) -and ($sdv -le 1.5) }
                'SD10B5' { $ok = ($sdv -gt 0.05) -and ($sdv -le 1.0) -and ($bdev -eq $bdev) -and ([math]::Abs($bdev) -le 5.0) }
                'SD10B10' { $ok = ($sdv -gt 0.05) -and ($sdv -le 1.0) -and ($bdev -eq $bdev) -and ([math]::Abs($bdev) -le 10.0) }
                'SD10B10F' {
                    $ok = ($sdv -gt 0.05) -and ($sdv -le 1.0) -and ($bdev -eq $bdev) -and ([math]::Abs($bdev) -le 10.0)
                    if ($ok) { $frozen = ([math]::Abs((W ($at[$i] - $at[$i - 1]))) -lt 0.05) -and ([math]::Abs((W ($tr[$i] - $tr[$i - 1]))) -gt 1.0); if ($frozen) { $ok = $false } }
                }
            }
            if ($ok) { $na++; $esum += $err; if ($err -gt 2.0) { $fa++ } } else { if ($err -le 0.5) { $fr++ } }
        }
        if ($nm -gt 100) {
            '        {0,-38} {1,5:N1}% | {2,5:N1}% | {3,5:N1}% | {4,5:N2} Grad' -f $pr[0], (100.0 * $na / $nm), (100.0 * $fa / [math]::Max(1, $na)), (100.0 * $fr / [math]::Max(1, $nm)), ($esum / [math]::Max(1, $na))
        }
    }
}
