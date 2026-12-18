# L_eff_bins.ps1 - effektiver Radstand aus Feld-Logs, mit zwei unabhaengigen Wahrheiten.
#
# ZWECK: die Frage "stimmt effWheelbaseFac?" beantworten, ohne sie zu raten.
#   omega  = v * tan(delta) / L_eff     ->   L_eff = v * tan(delta) * dt / dHeading
# Gemessen wird in 1-s-Fenstern, weil die Lage-Rate eines Dual-Empfaengers bei kurzer
# Basislinie pro Frame zu verrauscht ist: die Kreuzkorrelation gegen v*tan(delta) ist ueber
# +-5 Frames FLACH bei r = 0,02...0,13 (gemessen 2026-11-07) - es gibt keinen Peak, aus dem
# sich eine Verstaerkung lesen liesse. Ohne Signalschwelle setzt das Rauschen den Quotienten;
# genau daraus entstanden die widerspruechlichen Faktoren 1,38 (09-21) und 1,30 (10-04).
#
# ERGEBNIS 2026-11-07 (fuenf Logs, s. knowledge/10_heading.md B10.86): L_eff 2,04...2,53 m,
# Median 2,2 m gegen 2,14 m nominal -> Fac 1,03 -> effWheelbaseFac bleibt 1,0.
#
# Aufruf:  powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\analysis\L_eff_bins.ps1
#          .\tools\analysis\L_eff_bins.ps1 -Pat '2026-10-05*' -MinWheelDeg 10 -MinTurnDeg 8
#
# FALLE (zweimal zugeschlagen, 2026-11-07): PowerShell ist NICHT case-sensitiv. $la und $La
# sind DIESELBE Variable. Wer $liste=@() sammelt und danach $wert in "$list..."-Naehe schreibt,
# ueberschreibt den Sammler lautlos (Ergebnis: n=1 statt 392). Deshalb hier sprechende,
# eindeutige Namen und keine Gross-/Kleinschreibungs-Varianten.
#
# Spalten werden aus der HR_HDR-Zeile DES JEWEILIGEN Logs gelesen (nicht aus HR_HDR.current.txt):
# alte Logs haben andere Spaltenzahlen, dann wirft der Helper "no HR_HDR". Nach "HR," beginnt
# Spalte 0 mit t_ms - in der Kopfzeile steht "HR_HDR" an Position 0, daher NICHT vorsetzen.

param(
    [string]   $Pat         = '*.txt',
    [double]   $MinWheelDeg = 10.0,   # darunter ist tan(delta) zu klein gegen den Nullpunkt
    [double]   $MinTurnDeg  = 8.0,    # Drehung je Fenster; darunter setzt Rauschen den Quotienten
    [double]   $MinSpeedMps = 1.5,
    [double]   $WinSec      = 1.0,
    [int]      $MaxLogs     = 40
)

function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

function Pct($werte, [double]$p) {
    $s = @($werte | Sort-Object)
    if ($s.Count -eq 0) { return [double]::NaN }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))]
}


# Bewertet EIN Log. Gibt ein Objekt mit den beiden Verteilungen zurueck (oder $null).
function Measure-Leff([string]$Pfad, [double]$MinWheel, [double]$MinTurn, [double]$MinSpeed, [double]$Sec) {
    $txt = [IO.File]::ReadAllText($Pfad)
    $kopf = [regex]::Match($txt, 'HR_HDR,(?<r>[^<]*)')
    if (-not $kopf.Success) { return $null }
    $namen = @($kopf.Groups['r'].Value.Split(','))
    $spalte = @{}
    for ($n = 0; $n -lt $namen.Count; $n++) { $spalte[$namen[$n]] = $n }
    foreach ($braucht in 't_ms', 'v_mps', 'wheel_deg', 'att_hdg_deg', 'cog_deg') {
        if (-not $spalte.ContainsKey($braucht)) { return $null }
    }
    $iT = $spalte['t_ms']; $iV = $spalte['v_mps']; $iW = $spalte['wheel_deg']
    $iA = $spalte['att_hdg_deg']; $iC = $spalte['cog_deg']

    $zeilen = @()
    foreach ($treffer in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) { $zeilen += , ($treffer.Groups['r'].Value.Split(',')) }
    $schritt = [int][math]::Max(1, [math]::Round($Sec * 10.0))   # 10 Hz -> 10 Frames

    $listeLage = @(); $listeKurs = @()
    for ($k = 0; $k -lt ($zeilen.Count - $schritt); $k += $schritt) {
        $erst = $zeilen[$k]; $letzt = $zeilen[$k + $schritt]
        if ($erst.Count -le $iC -or $letzt.Count -le $iC) { continue }
        $dt = (([double]$letzt[$iT]) - ([double]$erst[$iT])) / 1000.0
        if ($dt -lt ($Sec * 0.7) -or $dt -gt ($Sec * 1.3)) { continue }      # Luecke im Log
        $v = [double]$letzt[$iV]; if ($v -lt $MinSpeed) { continue }
        $w = [double]$letzt[$iW]; if ([math]::Abs($w) -lt $MinWheel -or [math]::Abs($w) -gt 70) { continue }
        $dLage = Wrap180 (([double]$letzt[$iA]) - ([double]$erst[$iA]))
        if ([math]::Abs($dLage) -lt $MinTurn) { continue }
        # Drehsinn muss zur Lenkrichtung passen, sonst ist das Fenster nicht einfahrbar
        if (([math]::Sign($dLage) * [math]::Sign($w)) -eq -1) { continue }
        $bogen = $v * [math]::Tan([math]::Abs($w) * [math]::PI / 180.0) * $dt   # Meter je rad
        $wertLage = $bogen / ([math]::Abs($dLage) * [math]::PI / 180.0)
        if ($wertLage -gt 0.5 -and $wertLage -lt 15) { $listeLage += $wertLage }
        $dKurs = Wrap180 (([double]$letzt[$iC]) - ([double]$erst[$iC]))
        if ([math]::Abs($dKurs) -ge $MinTurn -and ([math]::Sign($dKurs) * [math]::Sign($w)) -eq 1) {
            $wertKurs = $bogen / ([math]::Abs($dKurs) * [math]::PI / 180.0)
            if ($wertKurs -gt 0.5 -and $wertKurs -lt 15) { $listeKurs += $wertKurs }
        }
    }
    return [pscustomobject]@{
        Datei = [IO.Path]::GetFileName($Pfad)
        Lage  = $listeLage
        Kurs  = $listeKurs
    }
}


$logs = @(Get-ChildItem -Filter $Pat -File | Where-Object { $_.Length -gt 200000 } |
          Sort-Object LastWriteTime -Descending | Select-Object -First $MaxLogs)
if ($logs.Count -eq 0) { Write-Output "Keine Logs fuer '$Pat'."; return }

Write-Output ("L_eff je Log: 1-s-Fenster, |Lenkw| >= {0:F0} Grad, Drehung >= {1:F0} Grad, v >= {2:F1} m/s" -f $MinWheelDeg, $MinTurnDeg, $MinSpeedMps)
Write-Output ("{0,-50} {1,6} {2,8} {3,8} {4,8} | {5,8} {6,8} {7,8}" -f 'Log', 'nLage', 'p25', 'p50', 'p75', 'nKurs', 'p50Kurs', 'p75Kurs')

$alleLage = @()
foreach ($log in $logs) {
    $m = Measure-Leff $log.FullName $MinWheelDeg $MinTurnDeg $MinSpeedMps $WinSec
    if ($null -eq $m) { continue }
    if ($m.Lage.Count -lt 3) {
        Write-Output ("{0,-50} {1,6}  (zu wenig eindeutige Fenster)" -f $m.Datei.Substring(0, [Math]::Min(50, $m.Datei.Length)), $m.Lage.Count)
        continue
    }
    $alleLage += $m.Lage
    Write-Output ("{0,-50} {1,6} {2,8:F2} {3,8:F2} {4,8:F2} | {5,8} {6,8:F2} {7,8:F2}" -f `
        $m.Datei.Substring(0, [Math]::Min(50, $m.Datei.Length)), $m.Lage.Count, (Pct $m.Lage 0.25), (Pct $m.Lage 0.5), (Pct $m.Lage 0.75), `
        $m.Kurs.Count, (Pct $m.Kurs 0.5), (Pct $m.Kurs 0.75))
}

if ($alleLage.Count -ge 4) {
    $med = Pct $alleLage 0.5
    Write-Output ''
    Write-Output ("GESAMT: L_eff p25/p50/p75 = {0:F2} / {1:F2} / {2:F2} m  (n={3} Fenster)" -f (Pct $alleLage 0.25), $med, (Pct $alleLage 0.75), $alleLage.Count)
    Write-Output ("        Beispiel Radstand 2,14 m -> Fac {0:F2}   (Fac 1,38 waere L_eff {1:F2} m)" -f ($med / 2.14), (1.38 * 2.14))
}

