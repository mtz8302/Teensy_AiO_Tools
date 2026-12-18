# _a1109_wq.ps1 - 2026-11-09. Faellt die Lenkwinkel-Qualitaet VOR oder NACH dem Heading?
#
# Hintergrund (B11.21e): `wq` = computeAngleQuality() = Fit-Konsistenz des Nullpunkt-Beobachters.
# Beim Knicklenker ohne Encoder ist der gerechnete Lenkwinkel die EINZIGE Quelle, und er speist
# die Modellrate (hbModelRateDegS). Die Rueckkopplung ist nur unterbrochen, solange wq
# rechtzeitig faellt. Dieses Werkzeug misst DEN ZEITVERSATZ.
#
#   Heading "schlecht" = att_q == 0  ODER  uni_hdgsd > 2  ODER  qf nicht 4/5
#   wq "eingebrochen"  = wq < Schwelle (Default 40)
# Fuer jedes Ereignis "Heading wird schlecht" wird gesucht, wann wq in einem Fenster von
# -3 s...+5 s einbricht. Negativ = wq war VORHER weg (gut), positiv = wq faellt ZU SPAET.
#
# Spalten (0-basiert): 0 t | 3 v | 5 att | 7 qf | 14 src | 15 state | 48 az_out
#                      54 wq | 89 uni_hdgsd | 91 att_q
param(
    [string]$Filter = '2026-11-09*.txt',
    [double]$WqLow = 40.0,
    [double]$SdBad = 2.0
)
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }

foreach ($f in @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $n = $rows.Count
    if ($n -lt 300) { continue }
    $t = New-Object double[] $n; $v = New-Object double[] $n; $wq = New-Object double[] $n
    $sd = New-Object double[] $n; $aq = New-Object double[] $n; $qf = New-Object double[] $n
    $bad = New-Object bool[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $p = $rows[$i].Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { $t[$i] = [double]::NaN; continue }
        $t[$i] = N $p[0]; $v[$i] = N $p[3]; $wq[$i] = N $p[54]
        $sd[$i] = N $p[89]; $aq[$i] = N $p[91]; $qf[$i] = N $p[7]
        $isBad = (($aq[$i] -eq 0) -or (($sd[$i] -eq $sd[$i]) -and ($sd[$i] -gt $SdBad)) -or (($qf[$i] -ne 4) -and ($qf[$i] -ne 5)))
        $bad[$i] = $isBad
    }

    # wq nach Heading-Zustand und Tempo
    $wqGood = New-Object System.Collections.Generic.List[double]
    $wqBad = New-Object System.Collections.Generic.List[double]
    $wqSlow = New-Object System.Collections.Generic.List[double]
    $wqFast = New-Object System.Collections.Generic.List[double]
    for ($i = 0; $i -lt $n; $i++) {
        if ($wq[$i] -ne $wq[$i]) { continue }
        if ($bad[$i]) { $wqBad.Add($wq[$i]) } else { $wqGood.Add($wq[$i]) }
        if ($v[$i] -lt 2.0) { $wqSlow.Add($wq[$i]) } else { $wqFast.Add($wq[$i]) }
    }

    # Zeitversatz je Ereignis "Heading wird schlecht"
    $lags = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $n; $i++) {
        if (-not ($bad[$i] -and -not $bad[$i - 1])) { continue }
        if ($t[$i] -ne $t[$i]) { continue }
        $t0 = $t[$i]
        $got = $false
        for ($q = [Math]::Max(0, $i - 30); $q -le [Math]::Min($n - 1, $i + 50); $q++) {
            if (($wq[$q] -eq $wq[$q]) -and ($wq[$q] -lt $WqLow)) { $lags.Add(($t[$q] - $t0) / 1000.0); $got = $true; break }
        }
        if (-not $got) { $lags.Add([double]::NaN) }
    }

    ''
    '=== {0}   (n {1}, wq-Schwelle {2:N0}, sd-Schwelle {3:N1})' -f $f.Name, $n, $WqLow, $SdBad
    '   wq  bei GUTEM Heading : p10 {0,5:N0} p50 {1,5:N0} p90 {2,5:N0}  (n {3})' -f (P $wqGood 0.1), (P $wqGood 0.5), (P $wqGood 0.9), $wqGood.Count
    '   wq  bei SCHLECHTEM    : p10 {0,5:N0} p50 {1,5:N0} p90 {2,5:N0}  (n {3})' -f (P $wqBad 0.1), (P $wqBad 0.5), (P $wqBad 0.9), $wqBad.Count
    '   wq  bei v < 2 m/s     : p10 {0,5:N0} p50 {1,5:N0} p90 {2,5:N0}  (n {3})' -f (P $wqSlow 0.1), (P $wqSlow 0.5), (P $wqSlow 0.9), $wqSlow.Count
    '   wq  bei v >= 2 m/s    : p10 {0,5:N0} p50 {1,5:N0} p90 {2,5:N0}  (n {3})' -f (P $wqFast 0.1), (P $wqFast 0.5), (P $wqFast 0.9), $wqFast.Count
    $ok = @($lags | Where-Object { $_ -eq $_ })
    '   Ereignisse "Heading wird schlecht": {0} | wq-Einbruch gefunden: {1}' -f $lags.Count, $ok.Count
    if ($ok.Count -gt 0) {
        '   Zeitversatz wq-Einbruch gegen Heading-Ereignis: p10 {0:N2} s  p50 {1:N2} s  p90 {2:N2} s' -f (P $ok 0.1), (P $ok 0.5), (P $ok 0.9)
        $spaet = @($ok | Where-Object { $_ -gt 0.5 }).Count
        '   davon ZU SPAET (mehr als 0,5 s nach dem Heading): {0} ({1:N0} %)' -f $spaet, (100.0 * $spaet / $ok.Count)
    }
}
