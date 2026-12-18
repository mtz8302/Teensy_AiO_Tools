# -----------------------------------------------------------------------------
# course_truth.ps1 - die WAHRHEIT aus den Positionen (2-s-Fit) und die Zielzahlen
# -----------------------------------------------------------------------------
# Warum: 'travel' ist eine Einzelframe-Ableitung und selbst zu verrauscht (p90
# 14...21 Grad/s, gemessen 10-12). GRUNDZIELE 1.0 verlangt deshalb einen
# Positionskurs als 2-s-Fit. Dieses Skript baut ihn (zentriertes Kleinste-
# Quadrate-Fit ueber +/-1 s, alle N Frames, dazwischen linear interpoliert) und
# misst damit: Band, Rate, das Gierraten-Verhaeltnis zum Lenkwinkel und den
# Vorlauf der Rausch-Indikatoren (Kreuzkorrelation).
#
# Aufruf:  .\course_truth.ps1 -Filter "2026-10-12 12-38*" [-Every 5] [-Window 10]
# -----------------------------------------------------------------------------
param(
    [string]$Filter = "2026-10-12*",
    [int]$Every = 5,          # Fit nur alle N Frames (dazwischen linear)
    [int]$Window = 10,        # +/- Frames fuer das Fit (10 = 2 s bei 10 Hz)
    # Sidehill-Term in der Modellrate (10-12, Betreiber-Hinweis AOG sidehillDraftGain):
    #   0 = aus (bisher), 1 = wie der CODE jetzt (delta + 0,12*roll, signFlip=true),
    #   2 = wie der BETREIBER (delta - 0,12*roll, "diese Grad wirken nicht auf die Gierrate")
    [int]$SideHillSign = 0,
    [double]$SideHillGain = 0.12,
    # Metrik fuer das Gierraten-Verhaeltnis:
    #   net = bisher: Netto-Kursaenderung ueber 1 s / MOMENTANE Modellrate. Bei pendelnder
    #         Fahrt loeschen sich die Ausschlaege der Wahrheit aus, das Modell nicht =>
    #         das Verhaeltnis wird kuenstlich KLEIN (10-12 als Artefakt erkannt).
    #   avg = korrigiert: 2-s-Kursaenderung der Wahrheit / 2-s-MITTEL der Modellrate =>
    #         beide Seiten ueber DIESELBE Spanne gemittelt, Pendeln faellt auf beiden raus.
    [string]$RateMetric = "avg"
)
$ErrorActionPreference = 'Continue'
$names = @(Get-Content "$PSScriptRoot\HR_HDR.current.txt" | Select-Object -Skip 1 | ForEach-Object { $_.Trim() })
$ix = @{}; for ($i = 0; $i -lt $names.Count; $i++) { $ix[$names[$i]] = $i }
function F($s) { return [double](($s -replace ",", ".")) }
function W180([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($x, $q) {
    if ($x -isnot [array]) { $x = $x.ToArray() }
    if ($x.Count -eq 0) { return [double]::NaN }
    $b = [double[]]$x.Clone(); [Array]::Sort($b)
    return $b[[int][math]::Floor($q * ($b.Count - 1))]
}
function SD($x) {
    if ($x -isnot [array]) { $x = $x.ToArray() }
    if ($x.Count -lt 2) { return 0.0 }
    $m = 0.0; foreach ($v in $x) { $m += $v }; $m /= $x.Count
    $s = 0.0; foreach ($v in $x) { $s += ($v - $m) * ($v - $m) }
    return [math]::Sqrt($s / ($x.Count - 1))
}
foreach ($f in (Get-ChildItem -File -Filter $Filter | Sort-Object Name)) {
    $raw = [IO.File]::ReadAllText($f.FullName)
    $ms = [regex]::Matches($raw, "(?:^|>)HR,(?<r>[^<]*)")
    if ($ms.Count -lt 100) { continue }
    $n = $ms.Count
    $lat = New-Object double[] $n; $lon = New-Object double[] $n
    $az = New-Object double[] $n;  $tr = New-Object double[] $n
    $wh = New-Object double[] $n;  $vv = New-Object double[] $n
    $aq = New-Object int[] $n;     $at = New-Object double[] $n
    $rs = New-Object double[] $n      # zo_res = Residuum des VWAS-Beobachters (Trim)
    $rl = New-Object double[] $n      # roll_deg = Seitenhang/Querneigung (roh, Vorzeichen!)
    $rb = New-Object double[] $n      # roll_bridge_deg = der Roll, den das MODELL benutzt
    $k = 0
    foreach ($m in $ms) {
        $c = $m.Groups["r"].Value.Split(",")
        if ($c.Count -lt 95) { continue }
        $lat[$k] = (F $c[$ix["lat"]]);      $lon[$k] = (F $c[$ix["lon"]])
        $az[$k] = (F $c[$ix["az_out"]]);    $tr[$k] = (F $c[$ix["travel"]])
        $wh[$k] = (F $c[$ix["wheel_deg"]]); $vv[$k] = (F $c[$ix["v_mps"]])
        $aq[$k] = [int](F $c[$ix["att_q"]]); $at[$k] = (F $c[$ix["att_hdg_deg"]])
        # zo_res gibt es erst ab dem 10-11-Log (101 alte vs 115 neue Spalten) -> 0 = kein Trim
        if ($ix.ContainsKey("zo_res") -and $ix["zo_res"] -lt $c.Count) { $rs[$k] = (F $c[$ix["zo_res"]]) } else { $rs[$k] = 0.0 }
        if ($ix.ContainsKey("roll_deg") -and $ix["roll_deg"] -lt $c.Count) { $rl[$k] = (F $c[$ix["roll_deg"]]) } else { $rl[$k] = 0.0 }
        if ($ix.ContainsKey("roll_bridge_deg") -and $ix["roll_bridge_deg"] -lt $c.Count) { $rb[$k] = (F $c[$ix["roll_bridge_deg"]]) } else { $rb[$k] = 0.0 }
        $k++
    }
    $n = $k
    # --- flache Projektion in Meter (lokal) ---------------------------------
    $latRef = $lat[0]
    $mPerLat = 111320.0
    $mPerLon = 111320.0 * [math]::Cos($latRef * 0.0174532925)
    $arrE = New-Object double[] $n; $arrN = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $arrE[$i] = ($lon[$i] - $lon[0]) * $mPerLon
        $arrN[$i] = ($lat[$i] - $lat[0]) * $mPerLat
    }
    # --- Wahrheit: zentriertes Fit alle $Every Frames -----------------------
    $truth = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) { $truth[$i] = [double]::NaN }
    for ($i = $Window; $i -lt ($n - $Window); $i += $Every) {
        $sN2 = 0.0; $sNE = 0.0
        for ($j = $i - $Window; $j -le $i + $Window; $j++) {
            $dN = $arrN[$j] - $arrN[$i]; $dE = $arrE[$j] - $arrE[$i]
            $sN2 += $dN * $dN; $sNE += $dN * $dE
        }
        if ($sN2 -lt 1e-6) { continue }
        $course = [math]::Atan2($sNE, $sN2) * 57.2957795
        $chN = $arrN[$i + $Window] - $arrN[$i - $Window]
        $chE = $arrE[$i + $Window] - $arrE[$i - $Window]
        $ch = [math]::Atan2($chE, $chN) * 57.2957795
        if ([math]::Abs((W180 ($course - $ch))) -gt 90.0) { $course += 180.0 }
        $truth[$i] = ($course + 360.0) % 360.0
    }
    $last = -1
    for ($i = 0; $i -lt $n; $i++) {
        if (-not [double]::IsNaN($truth[$i])) {
            if ($last -ge 0 -and ($i - $last) -gt 1) {
                for ($j = $last + 1; $j -lt $i; $j++) {
                    $w = ($j - $last) / [double]($i - $last)
                    $truth[$j] = ($truth[$last] + $w * (W180 ($truth[$i] - $truth[$last])) + 360.0) % 360.0
                }
            }
            $last = $i
        }
    }
    for ($i = 0; $i -lt $last; $i++) { if ([double]::IsNaN($truth[$i])) { $truth[$i] = $truth[$last] } }
    $oAz = New-Object System.Collections.Generic.List[double]
    $oTr = New-Object System.Collections.Generic.List[double]
    for ($i = $Window; $i -lt ($n - $Window); $i++) {
        if ($vv[$i] -lt 0.3) { continue }
        $oAz.Add((W180 ($az[$i] - $truth[$i]))); $oTr.Add((W180 ($tr[$i] - $truth[$i])))
    }
    $offAz = (P $oAz 0.5); $offTr = (P $oTr 0.5)

    # --- Kennzahlen ---------------------------------------------------------
    $band = New-Object System.Collections.Generic.List[double]
    $rate = New-Object System.Collections.Generic.List[double]
    $rateStraight = New-Object System.Collections.Generic.List[double]
    $rateTruth = New-Object System.Collections.Generic.List[double]
    $ratio = New-Object System.Collections.Generic.List[double]
    $rW = New-Object System.Collections.Generic.List[double]   # |Lenkwinkel| je Probe
    $rV = New-Object System.Collections.Generic.List[double]   # Geschwindigkeit je Probe
    $rT = New-Object System.Collections.Generic.List[int]      # Frame-Index (= Zeit, 10 Hz)
    $rR = New-Object System.Collections.Generic.List[double]   # |roll| je Probe (Seitenhang)
    # Modellrate (VORZEICHEN behalten!) fuer jeden Frame - einmal berechnet, damit die
    # avg-Metrik beide Seiten ueber DIESELBE Spanne (2 s) mitteln kann (10-12).
    # Modell: omega = 57,2958 * v * tan(delta_eff) / L, delta_eff = wheel - trim [+ Sidehill].
    $wmA = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $we = $wh[$i] - $rs[$i]
        if ($SideHillSign -ne 0) {
            $rl2 = if ($rb[$i] -ne 0.0) { $rb[$i] } else { $rl[$i] }
            if ($SideHillSign -eq 1) { $we = $we + ($SideHillGain * $rl2) } else { $we = $we - ($SideHillGain * $rl2) }
        }
        $wmA[$i] = 57.2957795 * $vv[$i] * [math]::Tan($we * 0.0174532925) / 2.5
    }
    for ($i = $Window + 1; $i -lt ($n - $Window); $i++) {
        if ($vv[$i] -lt 0.3) { continue }
        $band.Add([math]::Abs((W180 ($az[$i] - $truth[$i] - $offAz))))
        $step = [math]::Abs((W180 ($az[$i] - $az[$i - 1]))) * 10.0
        $rate.Add($step)
        $rtNow = [math]::Abs((W180 ($truth[$i] - $truth[$i - 1]))) * 10.0
        $rateTruth.Add($rtNow)
        if ($rtNow -le 1.0) { $rateStraight.Add($step) }
        $w1 = [math]::Abs((W180 ($truth[$i] - $truth[$i - 10])))
        # Wirksamer Winkel fuer die Modellrate: die Modellrate selbst kommt aus $wmA
        # (unten vorberechnet, VORZEICHEN behalten) - hier nur noch die Metrik-Wahl.
        #   net: 1-s-Netto der Wahrheit / momentane Modellrate (bisher)
        #   avg: 2-s-Kursaenderung der Wahrheit / 2-s-Mittel der Modellrate (korrigiert)
        if ($RateMetric -eq "net") {
            $wm = [math]::Abs($wmA[$i])
        } else {
            $w1 = [math]::Abs((W180 ($truth[$i + $Window] - $truth[$i - $Window]))) / (2.0 * $Window / 10.0)
            $sAcc = 0.0
            for ($j = $i - $Window; $j -le $i + $Window; $j++) { $sAcc += $wmA[$j] }
            $wm = [math]::Abs($sAcc / (2.0 * $Window + 1.0))
        }
        # GUELTIGKEITSFILTER (10-12): nur Proben, in denen das Modell ueberhaupt eine
        # nennenswerte Rate vorhersagt (|wm| >= 1 Grad/s), mit v >= 1 m/s und GUTER Lage.
        # Ohne ihn explodiert das Verhaeltnis in Zellen mit Lenkwinkel ~0 (Division durch
        # fast Null) - gemessen bis 28,8 in 12-30; ein Lerner wuerde dort nur Rauschen lernen.
        if ($wm -ge 1.0 -and $vv[$i] -ge 1.0 -and $aq[$i] -eq 1) {
            $ratio.Add($w1 / $wm); $rW.Add([math]::Abs($wh[$i] - $rs[$i])); $rV.Add($vv[$i]); $rT.Add($i)
            $rR.Add([math]::Abs($rl[$i]))
        }
    }
    # --- Rausch-Indikator und Kreuzkorrelation (Vorlauf) --------------------
    $noise = New-Object double[] $n
    for ($i = 2; $i -lt $n; $i++) { $noise[$i] = [math]::Abs((W180 ($at[$i] - $at[$i - 1]))) }
    $errS = New-Object double[] $n
    for ($i = 2; $i -lt ($n - 2); $i++) {
        $s = 0.0
        for ($j = $i - 2; $j -le $i + 2; $j++) { $s += [math]::Abs((W180 ($az[$j] - $truth[$j] - $offAz))) }
        $errS[$i] = $s / 5.0
    }
    $nA = New-Object System.Collections.Generic.List[double]
    $eA = New-Object System.Collections.Generic.List[double]
    for ($i = $Window + 2; $i -lt ($n - $Window - 2); $i++) {
        if ($vv[$i] -lt 0.5) { continue }
        $nA.Add($noise[$i]); $eA.Add($errS[$i])
    }
    $m = $nA.Count
    $bestK = 0; $bestC = -1e9; $corrLine = ""
    if ($m -gt 200) {
        $mn = 0.0; foreach ($v in $nA) { $mn += $v }; $mn /= $m
        $me = 0.0; foreach ($v in $eA) { $me += $v }; $me /= $m
        for ($lag = -10; $lag -le 10; $lag++) {
            $s = 0.0; $c = 0
            for ($i = 0; $i -lt $m; $i++) {
                $j = $i + $lag
                if ($j -lt 0 -or $j -ge $m) { continue }
                $s += ($nA[$i] - $mn) * ($eA[$j] - $me); $c++
            }
            if ($c -gt 100) {
                $s /= $c
                $corrLine += ("{0}:{1:N2} " -f $lag, $s)
                if ($s -gt $bestC) { $bestC = $s; $bestK = $lag }
            }
        }
    }
    ""
    "=== " + $f.Name
    ("   n={0} Frames   v>=0,3: {1}   Offset az_out->Wahrheit {2:N1} Grad   travel->Wahrheit {3:N1} Grad" -f $n, $band.Count, $offAz, $offTr)
    ("   BAND  |Heading-Wahrheit|   p50 {0:N2}  p90 {1:N2}  p95 {2:N2} Grad        (Ziel p95 <= 0,5)" -f (P $band 0.5), (P $band 0.9), (P $band 0.95))
    ("   RATE  |dHeading|/dt        p50 {0:N1}  p90 {1:N1}  p99 {2:N1} Grad/s       (Ziel p99 <= 1 auf Geraden)" -f (P $rate 0.5), (P $rate 0.9), (P $rate 0.99))
    ("   RATE nur Geraden (Wahrheit <= 1 Grad/s): n={0}  p50 {1:N1}  p90 {2:N1}  p99 {3:N1} Grad/s" -f $rateStraight.Count, (P $rateStraight 0.5), (P $rateStraight 0.9), (P $rateStraight 0.99))
    ("   WAHRHEIT dreht selbst:     p50 {0:N1}  p90 {1:N1}  p99 {2:N1} Grad/s" -f (P $rateTruth 0.5), (P $rateTruth 0.9), (P $rateTruth 0.99))
    ("   GIERRATE/Lenkwinkel [{0}, Sidehill={1} @ {2:N2}]: n={3}  p10 {4:N2}  p50 {5:N2}  p90 {6:N2}   (1,0 = Modell trifft)" -f $RateMetric, $SideHillSign, $SideHillGain, $ratio.Count, (P $ratio 0.1), (P $ratio 0.5), (P $ratio 0.9))
    # --- SKALA je Lenkwinkel x Geschwindigkeit (Basis fuer Lerner/adaptiven Filter)
    $wEdges = @(0.5, 1.0, 2.0, 4.0, 8.0, 15.0, 91.0)
    $vEdges = @(0.5, 1.0, 2.0, 3.0, 5.0, 99.0)
    "   SKALA je |Lenkwinkel| x v  (p50 [n])  -  Abhaengigkeit von Winkel UND Geschwindigkeit:"
    $hdr = "        v:  "
    for ($b = 0; $b -lt $vEdges.Count - 1; $b++) { $hdr += ("{0,12}" -f ("{0:N1}-{1:N1}" -f $vEdges[$b], $vEdges[$b + 1])) }
    $hdr
    for ($a = 0; $a -lt $wEdges.Count - 1; $a++) {
        $line = ("   {0,4:N1}-{1,4:N1} |" -f $wEdges[$a], $wEdges[$a + 1])
        for ($b = 0; $b -lt $vEdges.Count - 1; $b++) {
            $cell = New-Object System.Collections.Generic.List[double]
            for ($q = 0; $q -lt $ratio.Count; $q++) {
                if ($rW[$q] -ge $wEdges[$a] -and $rW[$q] -lt $wEdges[$a + 1] -and
                    $rV[$q] -ge $vEdges[$b] -and $rV[$q] -lt $vEdges[$b + 1]) { $cell.Add($ratio[$q]) }
            }
            if ($cell.Count -ge 8) { $line += ("{0,12}" -f ("{0:N2} [{1}]" -f (P $cell 0.5), $cell.Count)) }
            else { $line += ("{0,12}" -f "-") }
        }
        $line
    }
    # --- Seitenhang: Skala je Rollklasse (Vorzeichen mit ausgegeben) ---------
    $roEdges = @(0.3, 1.5, 3.0, 6.0, 90.0)
    "   SKALA je Querneigung (|roll|): p50 [n]  (mittleres VORZEICHEN des Roll in Klammern)"
    for ($a = 0; $a -lt $roEdges.Count - 1; $a++) {
        $cell = New-Object System.Collections.Generic.List[double]
        $sgn = New-Object System.Collections.Generic.List[double]
        for ($q = 0; $q -lt $ratio.Count; $q++) {
            if ($rR[$q] -ge $roEdges[$a] -and $rR[$q] -lt $roEdges[$a + 1]) {
                $cell.Add($ratio[$q]); $sgn.Add($rl[$rT[$q] - $Window])
            }
        }
        $ms = 0.0; foreach ($v in $sgn) { $ms += $v }
        if ($sgn.Count -gt 0) { $ms /= $sgn.Count }
        if ($cell.Count -ge 8) {
            ("     {0,4:N1}-{1,5:N1} Grad: p50 {2:N2} [{3}]  Vorzeichen {4,5:N1} Grad" -f $roEdges[$a], $roEdges[$a + 1], (P $cell 0.5), $cell.Count, $ms)
        } else {
            ("     {0,4:N1}-{1,5:N1} Grad: zu wenig Proben ({2})" -f $roEdges[$a], $roEdges[$a + 1], $cell.Count)
        }
    }
    # --- Zeitliche Veraenderung: Skala in 10-s-Fenstern ----------------------
    $winSec = 10
    $winFrames = $winSec * 10
    $winMed = New-Object System.Collections.Generic.List[double]
    $t0 = $rT[0]
    $idx = 0
    $wIdx = 0
    while ($idx -lt $ratio.Count) {
        $cell = New-Object System.Collections.Generic.List[double]
        $tEnd = $t0 + ($wIdx + 1) * $winFrames
        while ($idx -lt $ratio.Count -and $rT[$idx] -lt $tEnd) { $cell.Add($ratio[$idx]); $idx++ }
        if ($cell.Count -ge 20) { $winMed.Add((P $cell 0.5)) }
        $wIdx++
    }
    if ($winMed.Count -ge 3) {
        $difs = New-Object System.Collections.Generic.List[double]
        for ($q = 1; $q -lt $winMed.Count; $q++) { $difs.Add([math]::Abs($winMed[$q] - $winMed[$q - 1])) }
        ("   ZEITLICHE VERAENDERUNG der Skala: {0} Fenster a {1} s, p50 {2:N2}, Streuung(sd) {3:N3}, " -f $winMed.Count, $winSec, (P $winMed 0.5), (SD $winMed))
        ("     mittlere Aenderung je Fenster {0:N3} (p90 {1:N3}) -> das ist die noetige NACHFUEHR-GESCHWINDIGKEIT eines Lerners" -f (P $difs 0.5), (P $difs 0.9))
        ("     erste Fenster {0:N2}  ->  letzte Fenster {1:N2}   (Drift ueber die Fahrt)" -f $winMed[0], $winMed[$winMed.Count - 1])
    } else {
        "   ZEITLICHE VERAENDERUNG: zu wenige 10-s-Fenster mit genug Proben"
    }
    if ($m -gt 200) {
        ("   VORLAUF |dAttitude| -> Fehler: bester Lag {0} Frames ({1:N1} s), r={2:N3}" -f $bestK, ($bestK * 0.1), $bestC)
        ("     Korrelationen je Lag: {0}" -f $corrLine.Trim())
    }
}

