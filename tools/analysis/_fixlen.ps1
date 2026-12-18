param([string]$Match = '2026-10-06 20', [double]$MinV = 1.0,
      [double]$Lref = 2.50, [double]$Sidehill = 0.125, [double]$B1 = 1.0, [double]$B2 = 3.0)
# =================================================================================
# _fixlen.ps1 (2026-10-06) - Wie genau ist ein Fix-zu-Fix-Kurs ueber B Meter?
#   Betreiber-Ansatz (State 3): heading aus langen Fix-zu-Fix-Basen aus dem Ringpuffer.
#   Hier gemessen: fuer B = 2/5/10/20 m wird der Kurs aus den RAW-Positionen gebildet
#   und gegen die DUAL-ATTITUDE (Wahrheit) gestellt. Der Montage-Offset wird je B
#   selbst kalibriert (Median), damit nur die STREUUNG = die Genauigkeit uebrig bleibt.
#   Zusaetzlich gegen psi (was die Bridge ausgibt), gleiche Kalibrierung.
#   Spalten: 0 t, 1 lat, 2 lon, 3 v, 5 att, 11 psi
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W180([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function P([double[]]$a, [double]$p) { if ($null -eq $a -or $a.Count -eq 0) { return [double]::NaN }; $b = [double[]]$a.Clone(); [Array]::Sort($b); return $b[[int][math]::Floor($p * ($b.Count - 1))] }

foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $E = New-Object System.Collections.Generic.List[double]
    $Nn = New-Object System.Collections.Generic.List[double]
    $A = New-Object System.Collections.Generic.List[double]
    $S = New-Object System.Collections.Generic.List[double]
    $la0 = [double]::NaN; $lo0 = [double]::NaN
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 100) { continue }
        $la = N $p[1]; $lo = N $p[2]
        if (($la -ne $la) -or ($lo -ne $lo) -or ([math]::Abs($la) -lt 1.0)) { continue }
        if ($la0 -ne $la0) { $la0 = $la; $lo0 = $lo }
        $E.Add((($lo - $lo0) * 111320.0 * [math]::Cos($la * 0.017453292519943295)))
        $Nn.Add((($la - $la0) * 111320.0))
        $A.Add((N $p[5])); $S.Add((N $p[11]))
    }
    $k = $E.Count
    if ($k -lt 80) { continue }
    ''; '=' * 100
    ' {0}   (n={1})' -f $f.Name, $k
    '   {0,6} {1,6} {2,8} {3,8} {4,8} {5,8}   (Fehler des Kurses gegen die Dual-Attitude, Grad)' -f 'B_m', 'n', 'p50_att', 'p90_att', 'p50_psi', 'p90_psi'
    foreach ($Blen in @(2.0, 5.0, 10.0, 20.0)) { $j = 1
        $brg = New-Object System.Collections.Generic.List[double]
        $attE = New-Object System.Collections.Generic.List[double]
        $psiE = New-Object System.Collections.Generic.List[double]
        $j = 1
        for ($i = 0; $i -lt ($k - 2); $i++) {
            if ($j -le $i) { $j = $i + 1 }
            while ($j -lt $k) {
                $dx = $E[$j] - $E[$i]; $dy = $Nn[$j] - $Nn[$i]
                if ([math]::Sqrt($dx * $dx + $dy * $dy) -ge $Blen) { break }
                $j++
            }
            if ($j -ge $k) { break }
            $dx = $E[$j] - $E[$i]; $dy = $Nn[$j] - $Nn[$i]
            $brgDeg = (57.29577951308232 * [math]::Atan2($dx, $dy))
            if (($A[$j] -eq $A[$j]) -and ($S[$j] -eq $S[$j])) { $brg.Add($brgDeg); $attE.Add($brgDeg - $A[$j]); $psiE.Add($brgDeg - $S[$j]) }
        }
        if ($brg.Count -lt 20) { continue }
        $attE.ToArray() | ForEach-Object { $_ } | Out-Null
        $ea = New-Object System.Collections.Generic.List[double]
        $ep = New-Object System.Collections.Generic.List[double]
        $medA = (P $attE.ToArray() 0.5); $medP = (P $psiE.ToArray() 0.5)
        $ina = $attE.ToArray(); $inp = $psiE.ToArray()
        for ($z = 0; $z -lt $ina.Length; $z++) { $ea.Add([math]::Abs((W180 ($ina[$z] - $medA)))); $ep.Add([math]::Abs((W180 ($inp[$z] - $medP)))) }
        '   {0,6:N0} {1,6} {2,8:N2} {3,8:N2} {4,8:N2} {5,8:N2}' -f $Blen, $brg.Count, (P $ea.ToArray() 0.5), (P $ea.ToArray() 0.9), (P $ep.ToArray() 0.5), (P $ep.ToArray() 0.9)
    }
}

# =====================================================================================
# TEIL B (2026-10-11, Betreiber-Wunsch): LENKWINKELFEHLER attitude-FREI messen.
#   Wahrheit ist der POSITIONSKURS (Rohfixe 1/2), nie die Lage (in den 10-11-Logs ist
#   die Dual-Lage in 1232 von 1440 Frames unbrauchbar). Zwei verschachtelte Sehnen ab
#   demselben Startpunkt (B1=1 m, B2=3 m):
#      kappa = 2*(theta_B2 - theta_B1)/(B2 - B1)  [Grad/m]   omega = kappa*v  [Grad/s]
#      delta_geom = atan(omega*Lref/v)            [Grad, Lref nur fuer die Skala]
#   Je 1-Grad-Bin des gemeldeten Lenkwinkels: n, Median(delta_geom), Median(L_implied).
#   Linearer Fit ueber die Bin-Medianen:  delta_geom = k*d_rep + b
#      TRIM = -b  (Nullpunktfehler in Grad - haengt NICHT von Lref ab),  SKALA = k.
#   -Sidehill zieht den Roll-Term ab (d_rep = wheel - gain*roll); -Sidehill 0 vergleicht.
# =====================================================================================
''
'################ TEIL B: Lenkwinkel-Fehler aus dem POSITIONSKURS (attitude-frei) ################'
foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $px = New-Object System.Collections.Generic.List[double]
    $py = New-Object System.Collections.Generic.List[double]
    $vv = New-Object System.Collections.Generic.List[double]
    $wh = New-Object System.Collections.Generic.List[double]
    $ro = New-Object System.Collections.Generic.List[double]
    $la0 = [double]::NaN; $lo0 = [double]::NaN
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 100) { continue }
        $la = N $p[1]; $lo = N $p[2]
        if (($la -ne $la) -or ($lo -ne $lo) -or ([math]::Abs($la) -lt 1.0)) { continue }
        if ($la0 -ne $la0) { $la0 = $la; $lo0 = $lo }
        $px.Add((($lo - $lo0) * 111320.0 * [math]::Cos($la * 0.017453292519943295)))
        $py.Add((($la - $la0) * 111320.0))
        $vv.Add((N $p[3])); $wh.Add((N $p[10])); $ro.Add((N $p[6]))
    }
    $k = $px.Count
    if ($k -lt 80) { continue }
    $th1 = New-Object double[] $k
    $th2 = New-Object double[] $k
    for ($i = 0; $i -lt $k; $i++) { $th1[$i] = [double]::NaN; $th2[$i] = [double]::NaN }
    $j1 = 1; $j2 = 1
    for ($i = 0; $i -lt ($k - 2); $i++) {
        if ($j1 -le $i) { $j1 = $i + 1 }
        while ($j1 -lt $k) { $dx = $px[$j1] - $px[$i]; $dy = $py[$j1] - $py[$i]; if ([math]::Sqrt($dx * $dx + $dy * $dy) -ge $B1) { break }; $j1++ }
        if ($j1 -ge $k) { break }
        if ($j2 -lt $j1) { $j2 = $j1 }
        while ($j2 -lt $k) { $dx = $px[$j2] - $px[$i]; $dy = $py[$j2] - $py[$i]; if ([math]::Sqrt($dx * $dx + $dy * $dy) -ge $B2) { break }; $j2++ }
        if ($j2 -ge $k) { break }
        $th1[$i] = 57.29577951308232 * [math]::Atan2(($px[$j1] - $px[$i]), ($py[$j1] - $py[$i]))
        $th2[$i] = 57.29577951308232 * [math]::Atan2(($px[$j2] - $px[$i]), ($py[$j2] - $py[$i]))
    }
    $pts = New-Object System.Collections.Generic.List[object]
    for ($i = 1; $i -lt $k; $i++) {
        if (($th1[$i] -ne $th1[$i]) -or ($th2[$i] -ne $th2[$i])) { continue }
        if (($vv[$i] -ne $vv[$i]) -or ($vv[$i] -lt $MinV)) { continue }
        if (($wh[$i] -ne $wh[$i]) -or ($ro[$i] -ne $ro[$i])) { continue }
        $kap = 2.0 * (W180 ($th2[$i] - $th1[$i])) / ($B2 - $B1)
        $omDeg = $kap * $vv[$i]
        if ([math]::Abs($omDeg) -gt 60.0) { continue }
        $drep = $wh[$i] - $Sidehill * $ro[$i]
        $dgeo = 57.29577951308232 * [math]::Atan(($omDeg * 0.017453292519943295) * $Lref / $vv[$i])
        $limp = [double]::NaN
        if ([math]::Abs($omDeg) -gt 0.05) { $limp = $vv[$i] * [math]::Tan($drep * 0.017453292519943295) / ($omDeg * 0.017453292519943295) }
        $pts.Add([pscustomobject]@{ drep = $drep; dgeo = $dgeo; limp = $limp })
    }
    ''; '=' * 100
    ' {0}   n={1}   (B1={2} B2={3} m, Lref={4} m, Sidehill={5}, MinV={6})' -f $f.Name, $pts.Count, $B1, $B2, $Lref, $Sidehill, $MinV
    if ($pts.Count -lt 50) { '   zu wenige Frames'; continue }
    $grp = $pts | Group-Object { [int][math]::Round($_.drep) } | Sort-Object { [int]$_.Name }
    $kx = New-Object System.Collections.Generic.List[double]
    $ky = New-Object System.Collections.Generic.List[double]
    '   {0,7} {1,6} {2,10} {3,10}' -f 'd_rep', 'n', 'd_geom', 'L_impl_m'
    foreach ($g in $grp) {
        if ($g.Count -lt 15) { continue }
        $dg = @(($g.Group | ForEach-Object { $_.dgeo }) | Where-Object { -not [double]::IsNaN($_) })
        $li = @(($g.Group | ForEach-Object { $_.limp }) | Where-Object { -not [double]::IsNaN($_) })
        if ($dg.Count -lt 10) { continue }
        $mdg = (P $dg 0.5); $mli = (P $li 0.5)
        if ($mdg -ne $mdg) { continue }
        $kx.Add([double]$g.Name); $ky.Add($mdg)
        '   {0,7:N0} {1,6} {2,10:N2} {3,10:N2}' -f [double]$g.Name, $g.Count, $mdg, $mli
    }
    $n2 = $kx.Count
    if ($n2 -lt 4) { '   zu wenige Bins fuer den Fit'; continue }
    $sx = 0.0; $sy = 0.0; $sxx = 0.0; $sxy = 0.0
    for ($z = 0; $z -lt $n2; $z++) { $sx += $kx[$z]; $sy += $ky[$z]; $sxx += $kx[$z] * $kx[$z]; $sxy += $kx[$z] * $ky[$z] }
    $den = $n2 * $sxx - $sx * $sx
    if ([math]::Abs($den) -lt 1e-9) { '   Fit singulaer'; continue }
    $kk = ($n2 * $sxy - $sx * $sy) / $den
    $bb = ($sy - $kk * $sx) / $n2
    '   -> FIT d_geom = {0:N4}*d_rep {1:+0.00;-0.00}  =>  TRIM = {2:N2} Grad,  SKALA = {3:N3}' -f $kk, $bb, (-$bb), $kk
}

