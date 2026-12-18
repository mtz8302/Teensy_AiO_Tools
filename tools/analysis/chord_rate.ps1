# chord_rate.ps1 - Gierrate aus VERSCHIEDENEN Sehnenlaengen (B10.15) gegen die Modellrate.
#   Frage (Betreiber 10-25): "wir simulieren die verschiedenen sehnen, die die gierrate und
#   lenkwinkel ins verhaeltnis setzen" - welche Sehnenlaenge gibt eine STABILE Rate, und wie
#   verhaelt sie sich zur Rate aus dem Lenkwinkel (yr_raw)?
#   Methode: theta(b) = Richtung vom Fix vor b Metern zum aktuellen Fix. Zwei Laengen b1<b2
#   mit GEMEINSAMEM Endpunkt:  kappa = 2*(theta_b1 - theta_b2)/(b2 - b1),  omega = kappa*v.
#   Das Rauschen jeder Sehne ist 2 cm/b; der Hebel waechst mit (b2-b1). Der Vergleich der
#   PAARE untereinander zeigt, wo das Rauschen kippt.
param(
    [string]$Log = '',
    [string]$BandList = '1;2;3;4;6',
    [int]$Step = 5,
    [double]$MaxAgeS = 20.0
)
# Bandliste als TEXT mit ';' - eine [double[]]-Uebergabe zerlegt die deutsche Kultur falsch
# ("1,2,3" wird zu 123, bzw. "1.5" zu 15).
$Bands = @($BandList.Split(';') | ForEach-Object { [double]::Parse($_.Trim(), [Globalization.CultureInfo]::InvariantCulture) })
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $Root 'tools\analysis\HrLog.ps1')
$f = if ($Log) { Get-Item $Log } else { Get-ChildItem -Path $Root -File -Filter '*8-08*' | Select-Object -First 1 }
$d = Read-HrLog $f.FullName
$n = $d.n
# lokale Meter + kumulative Weglaenge
$pN = New-Object System.Collections.Generic.List[double]
$pE = New-Object System.Collections.Generic.List[double]
$pS = New-Object System.Collections.Generic.List[double]
$la0 = $d.pub_lat[0] * 0.0174532925
$acc = 0.0
for ($i = 0; $i -lt $n; $i++) {
    $pN.Add(($d.pub_lat[$i] - $d.pub_lat[0]) * 111320.0)
    $pE.Add(($d.pub_lon[$i] - $d.pub_lon[0]) * 111320.0 * [math]::Cos($la0)
    )
    if ($i -gt 0) {
        $dn = $pN[$i] - $pN[$i - 1]; $de = $pE[$i] - $pE[$i - 1]
        $acc += [math]::Sqrt($dn * $dn + $de * $de)
    }
    $pS.Add($acc)
}
# Praefixsummen der Modellrate (fuer das MITTEL ueber das Sehnenfenster)
$psY = [double[]]::new($n)
[double]$accY = 0.0
for ($i = 0; $i -lt $n; $i++) { $accY += $d.yr_raw[$i]; $psY[$i] = $accY }
# Bisektion: groesster Index k mit pS[k] <= ziel
function IndexAt([double]$ziel, [int]$hi) {
    $lo = 0; $h = $hi
    while ($lo -lt $h) {
        $mid = [int](($lo + $h + 1) / 2)
        if ($pS[$mid] -le $ziel) { $lo = $mid } else { $h = $mid - 1 }
    }
    return $lo
}
# Perzentil-Helfer (einmal global definiert)
$pct = { param($x, $q) if ($x.Count -eq 0) { [double]::NaN } else { $x[[int][math]::Floor($q * ($x.Count - 1))] } }
# Rate aus zwei Sehnen mit GEMEINSAMEM Endpunkt-Index $i (NaN wenn nicht messbar)
function RateAt([int]$i, [double]$b1, [double]$b2) {
    if ($i -lt 1 -or $i -ge $pS.Count) { return [double]::NaN }
    $k2 = IndexAt ($pS[$i] - $b2) $i
    $k1 = IndexAt ($pS[$i] - $b1) $i
    if (($pS[$i] - $pS[$k2]) -lt $b2 -or ($pS[$i] - $pS[$k1]) -lt $b1) { return [double]::NaN }
    $dn1 = $pN[$i] - $pN[$k1]; $de1 = $pE[$i] - $pE[$k1]
    $dn2 = $pN[$i] - $pN[$k2]; $de2 = $pE[$i] - $pE[$k2]
    $l1 = [math]::Sqrt($dn1 * $dn1 + $de1 * $de1); $l2 = [math]::Sqrt($dn2 * $dn2 + $de2 * $de2)
    if ($l1 -lt 0.05 -or $l2 -lt 0.05) { return [double]::NaN }
    $t1 = [math]::Atan2($de1, $dn1) * 57.2957795
    $t2 = [math]::Atan2($de2, $dn2) * 57.2957795
    $kappa = 2.0 * ((Wrap180 ($t1 - $t2)) * 0.0174532925) / ($l2 - $l1)
    return $kappa * $d.v_mps[$i] * 57.2957795
}
'=== {0}  ({1} Frames, jeder {2}., Baender {3} m)' -f $f.Name.Substring(0, [Math]::Min(46, $f.Name.Length)), $n, $Step, ($Bands -join '/')
$paare = @()
for ($a = 0; $a -lt $Bands.Count; $a++) {
    for ($b = $a + 1; $b -lt $Bands.Count; $b++) { $paare += , @($Bands[$a], $Bands[$b]) }
}
foreach ($band in @(@('v < 0,6  ', 0.05, 0.6), @('0,6-1,5  ', 0.6, 1.5), @('v >= 1,5 ', 1.5, 99.0))) {
    '--- {0}' -f $band[0]
    '    Paar        n  omega p50   p90    max|  |domega|p90   a(frisch)    R2  |  a(Fenster)   R2'
    foreach ($p in $paare) {
        $b1 = $p[0]; $b2 = $p[1]
        $w = New-Object System.Collections.Generic.List[double]
        $wm = New-Object System.Collections.Generic.List[double]
        $wmAvg = New-Object System.Collections.Generic.List[double]
        for ($i = 40; $i -lt $n - 1; $i += $Step) {
            if ($d.v_mps[$i] -lt $band[1] -or $d.v_mps[$i] -ge $band[2]) { continue }
            if ($d.pub_lat[$i] -eq 0) { continue }
            $k2 = IndexAt ($pS[$i] - $b2) $i
            $k1 = IndexAt ($pS[$i] - $b1) $i
            if (($pS[$i] - $pS[$k2]) -lt $b2 -or ($pS[$i] - $pS[$k1]) -lt $b1) { continue }
            if (($d.t[$i] - $d.t[$k2]) -gt ($MaxAgeS * 1000)) { continue }
            $dn1 = $pN[$i] - $pN[$k1]; $de1 = $pE[$i] - $pE[$k1]
            $dn2 = $pN[$i] - $pN[$k2]; $de2 = $pE[$i] - $pE[$k2]
            $l1 = [math]::Sqrt($dn1 * $dn1 + $de1 * $de1); $l2 = [math]::Sqrt($dn2 * $dn2 + $de2 * $de2)
            if ($l1 -lt 0.05 -or $l2 -lt 0.05) { continue }
            $t1 = [math]::Atan2($de1, $dn1) * 57.2957795
            $t2 = [math]::Atan2($de2, $dn2) * 57.2957795
            $kappa = 2.0 * ((Wrap180 ($t1 - $t2)) * 0.0174532925) / ($l2 - $l1)
            $w.Add($kappa * $d.v_mps[$i] * 57.2957795)
            $wm.Add($d.yr_raw[$i])
            # Mittel der Modellrate ueber genau das Sehnenfenster [k2..i]
            $lo2 = $k2 - 1
            [double]$sumY = $psY[$i]
            if ($lo2 -ge 0) { $sumY = $sumY - $psY[$lo2] }
            $wmAvg.Add($sumY / [double]($i - $k2 + 1))
        }
        if ($w.Count -lt 20) { '    {0,4}-{1,-4} {2,4}  zu wenige' -f $b1, $b2, $w.Count; continue }
        $aw = @($w | ForEach-Object { [math]::Abs($_) } | Sort-Object)
        # ZWEI Regressionen: omega_chord = a*omega_modell + b0
        #   a  gegen die AKTUELLE Modellrate      (frisch)
        #   a2 gegen das MITTEL der Modellrate ueber das Sehnenfenster (alt)
        # Die Sehne liefert ein MITTEL ueber ihr Fenster - ist sie nur "alt" oder "falsch"?
        $df = @()
        $sx = 0.0; $sy = 0.0; $sxx = 0.0; $sxy = 0.0; $syy = 0.0; $cnt = 0
        $sx2 = 0.0; $sxy2 = 0.0; $sxx2 = 0.0; $cnt2 = 0
        for ($k = 0; $k -lt $w.Count; $k++) {
            $df += [math]::Abs($w[$k] - $wm[$k])
            $ma = $wm[$k]
            if ([math]::Abs($ma) -lt 0.3) { continue }
            $sx += $ma; $sy += $w[$k]
            $sxx += $ma * $ma; $sxy += $ma * $w[$k]; $syy += $w[$k] * $w[$k]
            $cnt++
            $mw = $wmAvg[$k]
            if ([double]::IsNaN($mw) -or [math]::Abs($mw) -lt 0.3) { continue }
            $sx2 += $mw; $sxy2 += $mw * $w[$k]; $sxx2 += $mw * $mw
            $cnt2++
        }
        $an = [double]::NaN; $r2 = [double]::NaN; $an2 = [double]::NaN; $r2b = [double]::NaN
        if ($cnt -gt 10) {
            $den = $cnt * $sxx - $sx * $sx
            $den2 = $cnt * $syy - $sy * $sy
            if ([math]::Abs($den) -gt 1e-9 -and [math]::Abs($den2) -gt 1e-9) {
                $an = ($cnt * $sxy - $sx * $sy) / $den
                $r2 = [math]::Pow(($cnt * $sxy - $sx * $sy), 2) / ($den * $den2)
            }
        }
        if ($cnt2 -gt 10) {
            $den = $cnt2 * $sxx2 - $sx2 * $sx2
            $den2 = $cnt2 * $syy - $sy * $sy
            if ([math]::Abs($den) -gt 1e-9 -and [math]::Abs($den2) -gt 1e-9) {
                $an2 = ($cnt2 * $sxy2 - $sx2 * $sy) / $den
                $r2b = [math]::Pow(($cnt2 * $sxy2 - $sx2 * $sy), 2) / ($den * $den2)
            }
        }
        $ad = @($df | Sort-Object)
        $so = @($w | Sort-Object)                                   # sortiert! (p50 aus unsortiert war falsch)
        '    {0,4}-{1,-4} {2,4}  {3,7} {4,6} {5,6}   {6,7}   {7,7} {8,6}  |  {9,7} {10,6}' -f $b1, $b2, $w.Count, `
            [math]::Round((& $pct $so 0.5), 2), [math]::Round((& $pct $aw 0.9), 2), [math]::Round($aw[-1], 2), `
            [math]::Round((& $pct $ad 0.9), 2), `
            $(if ($cnt -gt 10) { [math]::Round($an, 3) } else { 'zu wen.' }), `
            $(if ($cnt -gt 10) { [math]::Round($r2, 2) } else { '-' }), `
            $(if ($cnt2 -gt 10) { [math]::Round($an2, 3) } else { 'zu wen.' }), `
            $(if ($cnt2 -gt 10) { [math]::Round($r2b, 2) } else { '-' })
    }
}

# --- Wie empfindlich ist die Methode gegen EINEN schlechten Fix am Endpunkt? -------
# Beide Sehnen haengen am AKTUELLEN Fix. Ein Fehler d senkrecht zur Fahrt dreht jede
# Sehne um d/b  ->  dkappa = 2*d*(1/b1 - 1/b2)/(b2-b1).  Die RATE mit Endpunkt i-1
# statt i zeigt das direkt: |omega(i) - omega(i-1)|.
'--- Endpunkt-Empfindlichkeit (gleiche Sehnen, Endpunkt einen Fix zurueck)'
$b1 = $Bands[0]; $b2 = $Bands[-1]
$sens = New-Object System.Collections.Generic.List[double]
for ($i = 60; $i -lt $n - 2; $i += $Step) {
    if ($d.v_mps[$i] -lt 1.5) { continue }
    $wa = RateAt $i $b1 $b2
    $wb = RateAt ($i - 1) $b1 $b2
    if ([double]::IsNaN($wa) -or [double]::IsNaN($wb)) { continue }
    $sens.Add([math]::Abs($wa - $wb))
}
if ($sens.Count -gt 10) {
    $ss = @($sens | Sort-Object)
    '    Paar {0}-{1} m: n={2}  |domega| p50 {3}  p90 {4}  max {5} Grad/s' -f $b1, $b2, $sens.Count, `
        [math]::Round((Pct $sens 0.5), 2), [math]::Round((& $pct $ss 0.9), 2), [math]::Round($ss[-1], 2)
}

# --- Wie oft ist der LETZTE Fix ueberhaupt schlecht? (Sprung gegen v*dt) ----------
# Das ist die Voraussetzung fuer jede Waechter-Logik: wieviele Frames springen mehr
# als der Weg, den die Geschwindigkeit hergibt?
$extra = New-Object System.Collections.Generic.List[double]
$n3 = 0; $n10 = 0; $tot = 0
for ($i = 40; $i -lt $n - 1; $i++) {
    if ($d.pub_lat[$i] -eq 0 -or $d.pub_lat[$i - 1] -eq 0) { continue }
    $dn = $pN[$i] - $pN[$i - 1]; $de = $pE[$i] - $pE[$i - 1]
    $dt = [math]::Max(0.01, ($d.t[$i] - $d.t[$i - 1]) / 1000.0)
    $e = [math]::Sqrt($dn * $dn + $de * $de) - $d.v_mps[$i] * $dt
    $extra.Add($e); $tot++
    if ($e -gt 0.30) { $n3++ }
    if ($e -gt 1.00) { $n10++ }
}
if ($tot -gt 100) {
    $es = @($extra | Sort-Object)
    '--- Fix-Spruenge: n={0}  Ueberweg p50 {1}  p99 {2}  max {3} m | >0,30 m: {4} ({5}%) | >1,00 m: {6} ({7}%)' -f `
        $tot, [math]::Round((Pct $extra 0.5), 2), [math]::Round((& $pct $es 0.99), 2), [math]::Round($es[-1], 2), `
        $n3, [math]::Round(100.0 * $n3 / $tot, 2), $n10, [math]::Round(100.0 * $n10 / $tot, 2)
}
