# _offset_and_turns.ps1 - Zwei Fragen in einem Werkzeug.
# TEIL A: Offset/Wahrheit. Rahmenfrei: E = wrap(psi - travel) auf geraden, sauberen,
#   schnellen Epochen. psi und travel sind BEIDE AOG-Frame -> der +88 kuerzt sich heraus,
#   und weil gerade gefahren wird, ist travel die wahre Fahrtrichtung. Damit ist E der
#   ECHTE Heading-Fehler von psi, ohne jeden Offset aus dem Log.
#   PA = psi_att (col 58) - aber nur auf Epochen, in denen sich die Spalte AENDERT
#   (sie aktualisiert nur, wenn ein Mess-Update laeuft; sonst haelt sie den alten Wert).
#   MO = mount_deg (col 21), R = wrap(att - travel) als Frame-Kontrolle (soll ~ -88).
# TEIL B: Echte Kurven. Episoden mit |d(att)/dt| > 10 Grad/s. Gemessen wird:
#   wahre Drehung (Integral ueber att) vs. publizierte (Integral ueber az_out) = "verlorene"
#   Grad, plus die Zaehler netclip (96), rl_clip (83), opp_yr != 0 (97), max out_lim (95).
param([string]$Filter = '2026-10-09*')
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }

'################ TEIL A: Offset / Wahrheit (psi gegen Fahrtrichtung) ################'
foreach ($f in @(Get-ChildItem -File -Filter $Filter | Sort-Object Name)) {
    $t = New-Object System.Collections.Generic.List[double]; $v = New-Object System.Collections.Generic.List[double]
    $psi = New-Object System.Collections.Generic.List[double]; $tr = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]; $az = New-Object System.Collections.Generic.List[double]
    $pa = New-Object System.Collections.Generic.List[double]; $mo = New-Object System.Collections.Generic.List[double]
    $aq = New-Object System.Collections.Generic.List[double]; $sd = New-Object System.Collections.Generic.List[double]
    $nc = New-Object System.Collections.Generic.List[double]; $rc = New-Object System.Collections.Generic.List[double]
    $ol = New-Object System.Collections.Generic.List[double]; $oy = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $t.Add((N $p[0])); $v.Add((N $p[3])); $psi.Add((N $p[11])); $tr.Add((N $p[62]))
        $at.Add((N $p[5])); $az.Add((N $p[48])); $pa.Add((N $p[58])); $mo.Add((N $p[21]))
        $aq.Add((N $p[91])); $sd.Add((N $p[89])); $nc.Add((N $p[96])); $rc.Add((N $p[83])); $ol.Add((N $p[95])); $oy.Add((N $p[97]))
    }
    $n = $t.Count; if ($n -lt 50) { continue }
    $E = New-Object System.Collections.Generic.List[double]; $R = New-Object System.Collections.Generic.List[double]
    $PA = New-Object System.Collections.Generic.List[double]; $PAl = New-Object System.Collections.Generic.List[double]
    $upd = 0; $prevPa = [double]::NaN
    for ($i = 1; $i -lt $n; $i++) {
        if ($pa[$i] -eq $pa[$i]) {
            if (($prevPa -ne $prevPa) -or ([math]::Abs($pa[$i] - $prevPa) -gt 0.0001)) { $upd++; $PA.Add($pa[$i]) }
            $prevPa = $pa[$i]
        }
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0
        if (($dt -le 0.005) -or ($dt -gt 0.5)) { continue }
        if (($v[$i] -ne $v[$i]) -or ($v[$i] -lt 1.0)) { continue }
        if (($at[$i] -ne $at[$i]) -or ($tr[$i] -ne $tr[$i]) -or ($psi[$i] -ne $psi[$i])) { continue }
        if (($aq[$i] -ne 1) -or ($sd[$i] -le 0.0) -or ($sd[$i] -gt 1.0)) { continue }
        $rate = [math]::Abs((W ($at[$i] - $at[$i - 1]))) / $dt
        if ($rate -gt 3.0) { continue }
        $E.Add((W ($psi[$i] - $tr[$i]))); $R.Add((W ($at[$i] - $tr[$i])))
    }
    '  {0,-50} n={1,5}  gerade/sauber n={2,4}  psi_att-Updates={3,5}' -f $f.Name, $n, $E.Count, $upd
    '     E = wrap(psi - travel)  [WAHRHEIT]: p50 {0,7:N2} Mittel {1,7:N2}   |   R = wrap(att - travel) [Frame]: p50 {2,7:N2}   |   psi_att(col58) p50 {3,7:N2}   |   mount p50 {4,7:N2}' -f `
        (Pk $E 0.5), ((([double](($E.ToArray() | Measure-Object -Average).Average)))), (Pk $R 0.5), (Pk $PA 0.5), (Pk $mo 0.5)
    '     -> Differenz psi_att-Spalte minus WAHRHEIT E: {0,7:N2} Grad   (gross = die Logspalte/der Offset passt nicht zur Wahrheit)' -f ((Pk $PA 0.5) - (Pk $E 0.5))
}

''
'################ TEIL B: echte Kurven - wurde begrenzt oder unterdrueckt? ################'
foreach ($f in @(Get-ChildItem -File -Filter $Filter | Sort-Object Name)) {
    $t = New-Object System.Collections.Generic.List[double]; $v = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]; $az = New-Object System.Collections.Generic.List[double]
    $cog = New-Object System.Collections.Generic.List[double]; $f2f = New-Object System.Collections.Generic.List[double]
    $mo2 = New-Object System.Collections.Generic.List[double]
    $nc = New-Object System.Collections.Generic.List[double]; $rc = New-Object System.Collections.Generic.List[double]
    $ol = New-Object System.Collections.Generic.List[double]; $oy = New-Object System.Collections.Generic.List[double]
    $wq = New-Object System.Collections.Generic.List[double]; $aq = New-Object System.Collections.Generic.List[double]
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $t.Add((N $p[0])); $v.Add((N $p[3])); $at.Add((N $p[5])); $az.Add((N $p[48]))
        $nc.Add((N $p[96])); $rc.Add((N $p[83])); $ol.Add((N $p[95])); $oy.Add((N $p[97]))
        $wq.Add((N $p[56])); $aq.Add((N $p[91]))
        # FALLE (10-11): `att` darf NICHT blind die Wahrheit sein! Der UM982 NULLT die Lage
        # (att=0, qf=0, sat=0) oder liefert Muell - beides erzeugt PHANTOM-"verlorene Grad"
        # (gemessen 6-52 t=148: 81,6 Grad "verloren", waehrend die Ausgabe 1...4 Grad daneben lag).
        # Die Lage zaehlt deshalb nur als Wahrheit, wenn sie zum PFAD passt.
        $cog.Add((N $p[4])); $f2f.Add((N $p[17])); $mo2.Add((N $p[21]))
    }
    $n = $t.Count; if ($n -lt 50) { continue }
    $eps = New-Object System.Collections.Generic.List[object]
    $i = 1
    $bad = 0
    while ($i -lt ($n - 2)) {
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0
        if (($dt -le 0.005) -or ($dt -gt 0.5) -or ($at[$i] -ne $at[$i]) -or ($at[$i - 1] -ne $at[$i - 1])) { $i++; continue }
        # Wahrheit nur, wenn die Lage zum PFAD passt (sonst Phantom-Verluste, siehe FALLE oben)
        $offU = if (($mo2[$i] -eq $mo2[$i]) -and ([math]::Abs($mo2[$i]) -gt 45.0)) { -$mo2[$i] } else { 88.3 }
        $refP = if (($f2f[$i] -eq $f2f[$i]) -and ($v[$i] -ge 1.0)) { $f2f[$i] } else { $cog[$i] }
        if (($at[$i] -eq 0.0) -or ($aq[$i] -ne 1) -or ($refP -ne $refP) -or ([math]::Abs((W ($at[$i] + $offU - $refP))) -gt 20.0)) { $bad++; $i++; continue }
        $rate = [math]::Abs((W ($at[$i] - $at[$i - 1]))) / $dt
        if ($rate -gt 10.0) {
            $s = $i - 1; $j = $i
            while ($j -lt ($n - 1)) {
                $dt2 = ($t[$j + 1] - $t[$j]) / 1000.0
                if (($dt2 -le 0.005) -or ($dt2 -gt 0.5)) { break }
                if (($at[$j + 1] -ne $at[$j + 1]) -or ($at[$j] -ne $at[$j])) { break }
                $r2 = [math]::Abs((W ($at[$j + 1] - $at[$j]))) / $dt2
                if ($r2 -lt 3.0) { break }
                $j++
            }
            $e = [math]::Min($n - 1, $j + 20)
            if (($e -gt $s + 2) -and ($t[$e] -gt $t[$s])) {
                $tru = W ($at[$e] - $at[$s]); $pub = W ($az[$e] - $az[$s])
                $nclip = 0; $rclip = 0; $opp = 0; $olmax = 0.0
                for ($k = $s; $k -le $e; $k++) {
                    if ($nc[$k] -eq 1) { $nclip++ }
                    if ($rc[$k] -eq 1) { $rclip++ }
                    if (($oy[$k] -eq $oy[$k]) -and ([math]::Abs($oy[$k]) -gt 0.01)) { $opp++ }
                    if (($ol[$k] -eq $ol[$k]) -and ([math]::Abs($ol[$k]) -gt $olmax)) { $olmax = [math]::Abs($ol[$k]) }
                }
                $eps.Add([pscustomobject]@{ t = $t[$s] / 1000.0; dur = ($t[$e] - $t[$s]) / 1000.0; tru = $tru; pub = $pub; lost = (W ($tru - $pub)); nc = $nclip; rc = $rclip; opp = $opp; ol = $olmax })
            }
            $i = $e
        }
        $i++
    }
    '     (Wahrheit ungueltig in {0} Frames - uebersprungen, sonst Phantom-Verluste)' -f $bad
    if ($eps.Count -gt 0) {
        $lost = New-Object System.Collections.Generic.List[double]
        foreach ($e2 in $eps) { $lost.Add([math]::Abs($e2.lost)) }
        '  {0,-50} echte Kurven (>10 Grad/s): {1,3}   |verlorene Grad| p50 {2,6:N2} max {3,6:N2}   | Kurven mit netclip {4}  rl_clip {5}  opp_yr {6}' -f $f.Name, $eps.Count, (Pk $lost 0.5), (Pk $lost 1.0), (($eps | Where-Object { $_.nc -gt 0 }).Count), (($eps | Where-Object { $_.rc -gt 0 }).Count), (($eps | Where-Object { $_.opp -gt 0 }).Count)
        foreach ($e3 in ($eps | Sort-Object { -[math]::Abs($_.lost) } | Select-Object -First 6)) {
            '       t={0,7:N1}s dauer={1,5:N1}s  wahre Drehung {2,7:N1}  publiziert {3,7:N1}  VERLOREN {4,7:N1}  | netclip {5,4} rl_clip {6,4} opp_yr {7,4} out_lim {8,6:N1}' -f $e3.t, $e3.dur, $e3.tru, $e3.pub, $e3.lost, $e3.nc, $e3.rc, $e3.opp, $e3.ol
        }
    }
}
