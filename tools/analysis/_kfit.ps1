param([string]$Match = '2026-10-06', [double]$MinV = 1.0, [double]$MinRoll = 3.0, [double]$WbLen = 2.14, [int]$Top = 3)
# =================================================================================
# _kfit.ps1 (2026-10-06) - Schaetzung von k = "deg Lenkwinkel je deg Roll"
#   Physik: auf dem Hang wird ein Teil des Radwinkels fuer die Drift-Kompensation
#   verbraucht und macht KEINE Gierrate. Also:
#       delta_noetig [deg] = rate_att[deg/s] * L / v      (Kleinwinkel)
#       k = (wheel_mess - delta_noetig) / roll
#   rate_att wird AUS DEM DUAL-ANTENNEN-HEADING gebildet (Spalte 5), also voellig
#   unabhaengig vom Radwinkel -> damit testen wir die Hypothese, nicht uns selbst.
#   Spalten (0-basiert nach 'HR,'): 0 t, 3 v, 5 att, 6 roll_raw, 7 qf, 10 wheel,
#   15 state, 47 roll_bridge, 89 uni_hdgsd
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function W180([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function P([double[]]$a, [double]$p) { if ($null -eq $a -or $a.Count -eq 0) { return [double]::NaN }; $b = [double[]]$a.Clone(); [Array]::Sort($b); return $b[[int][math]::Floor($p * ($b.Count - 1))] }

foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -ge 100) { $rows.Add($p) }
    }
    $n = $rows.Count
    if ($n -lt 60) { continue }
    $t = New-Object double[] $n; $v = New-Object double[] $n; $att = New-Object double[] $n
    $rr = New-Object double[] $n; $rb = New-Object double[] $n; $wh = New-Object double[] $n
    $sd = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]
        $t[$i] = Num $r[0]; $v[$i] = Num $r[3]; $att[$i] = Num $r[5]
        $rr[$i] = Num $r[6]; $rb[$i] = Num $r[47]; $wh[$i] = Num $r[10]; $sd[$i] = Num $r[89]
    }
    $kR = New-Object System.Collections.Generic.List[double]
    $kB = New-Object System.Collections.Generic.List[double]
    $rolls = New-Object System.Collections.Generic.List[double]
    $nElig = 0; $nRoll = 0
    for ($i = 1; $i -lt $n; $i++) {
        $dt = ($t[$i] - $t[$i - 1]) / 1000.0
        if (($v[$i] -le $MinV) -or ($dt -lt 0.05) -or ($dt -gt 0.25)) { continue }
        if (($att[$i] -eq $att[$i]) -and ($att[$i - 1] -eq $att[$i - 1]) -and ($wh[$i] -eq $wh[$i])) {
            $rate = (W180 ($att[$i] - $att[$i - 1])) / $dt
            if ([math]::Abs($rate) -lt 20.0) {
                $dNeed = $rate * $WbLen / $v[$i]
                $nElig++
                if (($rr[$i] -eq $rr[$i]) -and ([math]::Abs($rr[$i]) -gt $MinRoll)) {
                    $nRoll++; $rolls.Add($rr[$i])
                    $k1 = ($wh[$i] - $dNeed) / $rr[$i]
                    if ([math]::Abs($k1) -lt 1.0) { $kR.Add($k1) }
                }
                if (($rb[$i] -eq $rb[$i]) -and ([math]::Abs($rb[$i]) -gt $MinRoll)) {
                    $k2 = ($wh[$i] - $dNeed) / $rb[$i]
                    if ([math]::Abs($k2) -lt 1.0) { $kB.Add($k2) }
                }
            }
        }
    }
    $aR = $kR.ToArray(); $aB = $kB.ToArray(); $aRo = $rolls.ToArray()
    ''; '=' * 96
    ' {0}' -f $f.Name
    '   auswertbare Epochen (v>{0}, dt ok, att ok): {1}   davon mit |roll|>{2} Grad: {3}' -f $MinV, $nElig, $MinRoll, $nRoll
    if ($aRo.Length -gt 0) { '   Roll-Werte dort: p10 {0:N1}  p50 {1:N1}  p90 {2:N1} Grad' -f (P $aRo 0.1), (P $aRo 0.5), (P $aRo 0.9) }
    if ($aR.Length -gt 8) { '   k (roher Dual-Roll):  p10 {0:N3}  p50 {1:N3}  p90 {2:N3}  deg/deg   (n={3})' -f (P $aR 0.1), (P $aR 0.5), (P $aR 0.9), $aR.Length }
    if ($aB.Length -gt 8) { '   k (bridged Roll):     p10 {0:N3}  p50 {1:N3}  p90 {2:N3}  deg/deg   (n={3})' -f (P $aB 0.1), (P $aB 0.5), (P $aB 0.9), $aB.Length }
    if ($aR.Length -le 8) { '   -> zu wenige Hang-Epochen (Roll zu klein oder Attitude dort nicht sauber) -> fuer k brauchen wir eine Fahrt mit echter Querneigung und >=20 s Geradeausfahrt' }
}
