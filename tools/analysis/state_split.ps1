# -----------------------------------------------------------------------------
# state_split.ps1 - WELCHER ZUSTAND kostet die Guete? (Empfangslage, GRUNDZIELE 3.2)
# -----------------------------------------------------------------------------
# Warum: "Bei gutem Empfang war die seitherige Loesung ueberwiegend gut, schlecht war
# es bei schwierigem und ganz schlechtem Empfang." Also muss die Auswertung nach
# ZUSTAENDEN trennen, nicht ueber alle Frames mitteln. Zustaende (GRUNDZIELE 3.2):
#   A gute Lage        att_q = 1            + Positionen gut   -> soll treu UND schnell
#   B Lage zweifelhaft att_q = 0, v >= 0,5  + Positionen gut   -> stetig, halten
#   C sehr langsam     att_q = 0, v <  0,5  + Positionen gut   -> halten/rampen
#   D alles schlecht   Positionen schlecht (pos_age zu alt)    -> halten, nie springen
#   T Tor offen        att_q = -1 (Empfaenger meldet keine Zahl) -> Kette entscheidet
# Kennzahlen je Zustand: Anteil, BAND (p95 |Heading - 2-s-Fit|) und ZWEI Raten:
#   RATE-GERADEN = |dHeading|/dt nur wo die WAHRHEIT selbst gerade ist (<= 1 Grad/s)
#                  -> DORT gilt die harte 1-Grad/s-Forderung (GRUNDZIELE 1.0),
#   JITTER       = |d(Heading - Wahrheit)|/dt ueber alle Frames: in der Kurve steckt die
#                  echte Drehung in beiden Summanden und faellt in der Differenz heraus ->
#                  das ist das Ruetteln, unabhaengig davon ob gerade oder Kurve
#                  (Grenze: zulaessig = max(1 Grad/s, k*omega_phys), Kurven-Regel).
# Beides ZEITbasiert ueber die Log-Zeitstempel (5/10/20 Hz vergleichbar).
# Aufruf:  .\state_split.ps1 -Filter "2026-10-12*"
# -----------------------------------------------------------------------------
param(
    [string]$Filter = "2026-10-12*",
    [int]$Window = 10,        # +/- Frames fuer das 2-s-Fit
    [int]$Every = 5,          # Fit nur alle N Frames (dazwischen linear)
    [double]$PosAgeMaxMs = 2000.0,
    [int]$FixGood = 4,        # fixQ >= 4 = RTK-Klasse
    [double]$ChordM = 5.0     # Bogenlaenge des Kandidaten (Ringpuffer-Kurs), Meter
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
foreach ($f in (Get-ChildItem -File -Filter $Filter | Sort-Object Name)) {
    $raw = [IO.File]::ReadAllText($f.FullName)
    $ms = [regex]::Matches($raw, "(?:^|>)HR,(?<r>[^<]*)")
    if ($ms.Count -lt 200) { continue }
    $n0 = $ms.Count
    $tms = New-Object double[] $n0
    $lat = New-Object double[] $n0; $lon = New-Object double[] $n0
    $az = New-Object double[] $n0;  $vv = New-Object double[] $n0
    $fix = New-Object int[] $n0;    $aq = New-Object int[] $n0
    $pa = New-Object double[] $n0
    $wh = New-Object double[] $n0     # wheel_deg (10): traegt das Modell
    $zs = New-Object double[] $n0     # zo_res: Trim-Korrektur des VWAS-Beobachters
    $stt = New-Object string[] $n0    # state (13): der ZUSTAND DER BRIDGE, nicht att_q (B10.36)
    $k = 0
    foreach ($m in $ms) {
        $c = $m.Groups["r"].Value.Split(",")
        if ($c.Count -lt 95) { continue }
        $tms[$k] = (F $c[0]) / 1000.0
        $lat[$k] = (F $c[1]); $lon[$k] = (F $c[2]); $vv[$k] = (F $c[3])
        $fix[$k] = [int](F $c[9]); $pa[$k] = (F $c[32])
        $az[$k] = (F $c[48]); $aq[$k] = [int](F $c[91]); $wh[$k] = (F $c[10])
        $stt[$k] = $c[$ix["state"]]
        if ($ix.ContainsKey("zo_res") -and $ix["zo_res"] -lt $c.Count) { $zs[$k] = (F $c[$ix["zo_res"]]) } else { $zs[$k] = 0.0 }
        $k++
    }
    $n = $k
    if ($n -lt 200) { continue }
    # --- 2-s-Fit-Wahrheit (Positionen, unabhaengig von Attitude/Modell) ---------
    $pE = New-Object double[] $n; $pN = New-Object double[] $n
    $mPerLon = 111320.0 * [math]::Cos($lat[0] * 0.0174532925)
    for ($i = 0; $i -lt $n; $i++) { $pE[$i] = ($lon[$i] - $lon[0]) * $mPerLon; $pN[$i] = ($lat[$i] - $lat[0]) * 111320.0 }
    $tr2 = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) { $tr2[$i] = [double]::NaN }
    $last = -1
    for ($i = $Window; $i -lt $n - $Window; $i += $Every) {
        $sN2 = 0.0; $sNE = 0.0
        for ($j = $i - $Window; $j -le $i + $Window; $j++) {
            $dN = $pN[$j] - $pN[$i]; $dE = $pE[$j] - $pE[$i]
            $sN2 += $dN * $dN; $sNE += $dN * $dE
        }
        if ($sN2 -lt 1e-6) { continue }
        $c1 = [math]::Atan2($sNE, $sN2) * 57.2957795
        $ch = [math]::Atan2(($pE[$i + $Window] - $pE[$i - $Window]), ($pN[$i + $Window] - $pN[$i - $Window])) * 57.2957795
        if ([math]::Abs((W180 ($c1 - $ch))) -gt 90.0) { $c1 += 180.0 }
        $tr2[$i] = ($c1 + 360.0) % 360.0
        if ($last -ge 0 -and ($i - $last) -gt 1) {
            for ($j = $last + 1; $j -lt $i; $j++) {
                $w = ($j - $last) / [double]($i - $last)
                $tr2[$j] = ($tr2[$last] + $w * (W180 ($tr2[$i] - $tr2[$last])) + 360.0) % 360.0
            }
        }
        $last = $i
    }
    if ($last -lt 0) { continue }
    for ($i = 0; $i -lt $last; $i++) { if ([double]::IsNaN($tr2[$i])) { $tr2[$i] = $tr2[$last] } }
    $oA = New-Object System.Collections.Generic.List[double]
    for ($i = $Window; $i -lt $n - $Window; $i++) { if ($vv[$i] -ge 0.3) { $oA.Add((W180 ($az[$i] - $tr2[$i]))) } }
    $offAz = (P $oA 0.5)
    # --- KANDIDAT fuer Zustand B: Ringpuffer-Kurs ueber die Bogenlaenge B ----------
    # Rueckwaerts-Sehne ueber B Meter (real-time fahrbar). Die Sehne zeigt die Richtung
    # am ANFANG des Bogens; ihr Nachlauf ist 0,5*omega*T (GRUNDZIELE 2.1) und wird mit
    # der MODELL-Gierrate korrigiert (Lenkwinkel trim-korrigiert, v, L). Also:
    # POSITIONEN liefern das Absolute, GIERRATE + LENKWINKEL tragen das Modell.
    # Zum Vergleich zusaetzlich die Ringpuffer-RATE (d Kurs/dt) - sie ist die
    # rueckwirkende Gierrate ueber dieselbe Bogenlaenge.
    $candDeg = New-Object double[] $n        # korrigierter Ringpuffer-Kurs
    $candRawDeg = New-Object double[] $n     # ungekorrigierte Sehne (zeigt den Nachlauf)
    for ($i = 0; $i -lt $n; $i++) { $candDeg[$i] = [double]::NaN; $candRawDeg[$i] = [double]::NaN }
    $fE = New-Object System.Collections.Generic.List[double]
    $fN = New-Object System.Collections.Generic.List[double]
    $fT = New-Object System.Collections.Generic.List[double]
    $fI = New-Object System.Collections.Generic.List[int]
    for ($i = 0; $i -lt $n; $i++) {
        if ($fE.Count -gt 0) {
            $dE = $pE[$i] - $fE[$fE.Count - 1]; $dN = $pN[$i] - $fN[$fN.Count - 1]
            if (($dE * $dE + $dN * $dN) -lt 0.0004) { continue }   # < 2 cm = kein neuer Fix
        }
        $fE.Add($pE[$i]); $fN.Add($pN[$i]); $fT.Add($tms[$i]); $fI.Add($i)
    }
    $nf = $fE.Count
    if ($nf -gt 5) {
        $kc = 0
        for ($i = 0; $i -lt $n; $i++) {
            while (($kc + 1) -lt $nf -and $fI[$kc + 1] -le $i) { $kc++ }
            $kb = $kc
            while ($kb -gt 0) {
                $dE = $fE[$kc] - $fE[$kb]; $dN = $fN[$kc] - $fN[$kb]
                if (($dE * $dE + $dN * $dN) -ge ($ChordM * $ChordM)) { break }
                $kb--
            }
            if ($kb -eq $kc) { continue }
            $dE = $fE[$kc] - $fE[$kb]; $dN = $fN[$kc] - $fN[$kb]
            if (($dE * $dE + $dN * $dN) -lt 0.25) { continue }
            $raw = [math]::Atan2($dE, $dN) * 57.2957795
            $candRawDeg[$i] = ($raw + 360.0) % 360.0
            $T = $fT[$kc] - $fT[$kb]
            # Modell-Gierrate am AKTUELLEN Frame (Vorzeichen aus dem Lenkwinkel)
            $we = $wh[$i] - $zs[$i]
            $om = 57.2957795 * $vv[$i] * [math]::Tan($we * 0.0174532925) / 2.5
            $candDeg[$i] = (($raw + 0.5 * $om * $T) + 360.0) % 360.0
        }
    }

    # --- je Zustand sammeln ----------------------------------------------------
    $stName = @("A LIVE", "B BRIDGE/COAST (Fahrt)", "C BRIDGE/COAST Schleichfahrt", "D Positionen schlecht", "T DEADRECKON/TIMEOUT/INIT")
    $sBand = New-Object 'System.Collections.Generic.List[double][]' 5
    $sRate = New-Object 'System.Collections.Generic.List[double][]' 5
    $sStraight = New-Object 'System.Collections.Generic.List[double][]' 5
    $sJit = New-Object 'System.Collections.Generic.List[double][]' 5
    $sCBand = New-Object 'System.Collections.Generic.List[double][]' 5
    $sCJit = New-Object 'System.Collections.Generic.List[double][]' 5
    $sCStr = New-Object 'System.Collections.Generic.List[double][]' 5
    $sBad = New-Object int[] 5
    $sCnt = New-Object int[] 5
    $sCCnt = New-Object int[] 5
    for ($s = 0; $s -lt 5; $s++) {
        $sBand[$s] = New-Object System.Collections.Generic.List[double]
        $sRate[$s] = New-Object System.Collections.Generic.List[double]
        $sStraight[$s] = New-Object System.Collections.Generic.List[double]
        $sJit[$s] = New-Object System.Collections.Generic.List[double]
        $sCBand[$s] = New-Object System.Collections.Generic.List[double]
        $sCJit[$s] = New-Object System.Collections.Generic.List[double]
        $sCStr[$s] = New-Object System.Collections.Generic.List[double]
    }
    $tot = 0
    for ($i = $Window + 1; $i -lt $n - $Window; $i++) {
        if ($vv[$i] -lt 0.3) { continue }                     # Stand ist kein Fahrzustand
        if ([double]::IsNaN($tr2[$i])) { continue }
        $dtF = $tms[$i] - $tms[$i - 1]
        if ($dtF -le 0.02 -or $dtF -gt 1.0) { continue }
        $posGood = ($pa[$i] -lt $PosAgeMaxMs) -and ($fix[$i] -ge $FixGood)
        $sn = $stt[$i]; $q = if ($sn -eq "LIVE") { 1 } elseif (($sn -eq "BRIDGE") -or ($sn -eq "COAST")) { 0 } else { -1 }
        if ($q -eq -1) { $s = 4 }
        elseif (-not $posGood) { $s = 3 }
        elseif ($q -eq 1) { $s = 0 }
        elseif ($vv[$i] -ge 0.5) { $s = 1 }
        else { $s = 2 }
        $b = [math]::Abs((W180 ($az[$i] - $tr2[$i] - $offAz)))
        $r = [math]::Abs((W180 ($az[$i] - $az[$i - 1]))) / $dtF
        # 1-Grad/s gilt NUR auf der Geraden; in der Kurve oeffnet die Physik
        # (Kurven-Regel). Deshalb: Rate auf Geraden getrennt, plus der Jitter als
        # Rate des FEHLERS (dort faellt die echte Drehung heraus).
        $rtNow = [math]::Abs((W180 ($tr2[$i] - $tr2[$i - 1]))) / $dtF
        $jit = [math]::Abs((W180 (($az[$i] - $tr2[$i]) - ($az[$i - 1] - $tr2[$i - 1])))) / $dtF
        $sBand[$s].Add($b); $sRate[$s].Add($r); $sJit[$s].Add($jit)
        if ($rtNow -le 1.0) { $sStraight[$s].Add($r) }
        # Kandidat: Ringpuffer-Kurs (B Meter, Nachlauf mit der Modellrate korrigiert)
        if (-not [double]::IsNaN($candDeg[$i])) {
            # ACHTUNG: der Ringpuffer-Kurs ist schon im KURS-Frame (wie die Wahrheit) -
            # nur az_out braucht den Montage-Offset. Kein offAz hier!
            $cb = [math]::Abs((W180 ($candDeg[$i] - $tr2[$i])))
            $cj = 0.0
            if (-not [double]::IsNaN($candDeg[$i - 1])) {
                $cj = [math]::Abs((W180 (($candDeg[$i] - $tr2[$i]) - ($candDeg[$i - 1] - $tr2[$i - 1])))) / $dtF
            }
            $sCBand[$s].Add($cb); $sCJit[$s].Add($cj)
            if ($rtNow -le 1.0) { $sCStr[$s].Add($cj) }
            $sCCnt[$s] = $sCCnt[$s] + 1
        }
        if ($b -gt 2.0) { $sBad[$s] = $sBad[$s] + 1 }
        $sCnt[$s] = $sCnt[$s] + 1
        $tot++
    }
    if ($tot -lt 100) { continue }
    ""
    "=== $($f.BaseName)"
    "   Frames (fahrend): $tot   Fit-Offset az_out->Wahrheit $([math]::Round($offAz,1)) Grad"
    "   Zustand               Anteil    BAND p50/p95 Grad     RATE Geraden p90/p99    JITTER p50/p99 Grad/s    Frames >2 Grad"
    for ($s = 0; $s -lt 5; $s++) {
        if ($sCnt[$s] -lt 30) { continue }
        $share = 100.0 * $sCnt[$s] / $tot
        "   {0,-20} {1,4:N0} %   {2,5:N2} / {3,6:N2}       {4,4:N1} / {5,5:N1}         {6,4:N1} / {7,5:N1}          {8,4:N0} %" -f `
            $stName[$s], $share, (P $sBand[$s] 0.5), (P $sBand[$s] 0.95), (P $sStraight[$s] 0.9), (P $sStraight[$s] 0.99), (P $sJit[$s] 0.5), (P $sJit[$s] 0.99), (100.0 * $sBad[$s] / $sCnt[$s])
    }
    "   --- KANDIDAT Zustand B: Ringpuffer-Kurs $ChordM m, Sehnen-Nachlauf mit der Modellrate korrigiert (0,5*omega*T) ---"
    "   Zustand               n(Kand)  BAND p50/p95 Grad     RATE Geraden p90/p99    JITTER p50/p99 Grad/s"
    for ($s = 0; $s -lt 5; $s++) {
        if ($sCCnt[$s] -lt 30) { continue }
        "   {0,-20} {1,5}   {2,5:N2} / {3,6:N2}        {4,4:N1} / {5,5:N1}         {6,4:N1} / {7,5:N1}" -f `
            $stName[$s], $sCCnt[$s], (P $sCBand[$s] 0.5), (P $sCBand[$s] 0.95), (P $sCStr[$s] 0.9), (P $sCStr[$s] 0.99), (P $sCJit[$s] 0.5), (P $sCJit[$s] 0.99)
    }
}
