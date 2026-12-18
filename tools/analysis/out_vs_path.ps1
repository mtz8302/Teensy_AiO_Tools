# out_vs_path.ps1 - wie weit liegt die AUSGABE von einer unabhaengigen Kurs-Wahrheit weg?
#
# ZWECK: die Betreiber-Frage "Heading falsch" in Zahlen beantworten, OHNE die Ausgabe mit sich
# selbst zu vergleichen. Wahrheit ist der Positionskurs (travelWitnessDeg, Spalte travel_wit).
# Ausgegeben werden LAGE (att_hdg_deg), AUSGABE (az_out) und COG gegen diese Wahrheit, jeweils
# um ihren eigenen Median bereinigt (der Montageversatz ist eine Konstante und interessiert nicht).
#
# DER TRICK GEGEN NACHLAUF: mit -MaxRateDegS wird auf Frames begrenzt, in denen sich die Lage
# kaum dreht (Geradeaus). Dort kann Nachlauf keine Rolle spielen - bleibt die Ausgabe trotzdem
# schlechter als die Lage, ist es ein AUSWAHL-/Rechenfehler. Gemessen 2026-11-07:
#   Geradeaus: Lage p90 2,8 / 4,8 Grad, Ausgabe p90 3,8 / 6,0 Grad   (Unterschied ~1 Grad)
#   alle     : Lage p90 4,6 / 7,1 Grad, Ausgabe p90 13,6 / 13,5 Grad (Unterschied ~7 Grad)
# -> der Mehraufwand der Ausgabe ist NACHLAUF in Kurven, kein Auswahlfehler. Deshalb wurde
#    1.2a (Lage gegen Pfad gaten) verworfen: siehe B10.89.
#
# FALLE (2026-11-07, zwei Fehlmessungen gekostet): `travel_wit` schreibt bei UNGUELTIG
# **-1.0** (hr_writer.h: `travelWitnessValid ? travelWitnessDeg : -1.0f`), NICHT 0. Wer nur
# |x| > 0 prueft, nimmt den Sentinel mit und bekommt Medianabweichungen von 50+ Grad.
#
# FALLE 2: `f2f_deg` (Fix-zu-Fix) ist KEINE brauchbare Wahrheit - `dir_ref_m` ist im Mittel nur
# 0,13 m lang, die Richtung daraus ist Zufall (p90-Abweichung 115 Grad gemessen). Nur der
# Witness ueber 1...5 m traegt.
#
# Aufruf: powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\analysis\out_vs_path.ps1 -Datei sim_out.txt
#         -MaxRateDegS 2   (nur Geradeaus)   |   999 (alle Frames)

param(
    [Parameter(Mandatory = $true)][string]$Datei,
    [double]$MinSpeedMps = 1.0,
    [double]$MaxRateDegS = 999.0
)

Set-Location (Split-Path $PSScriptRoot -Parent) | Out-Null
. (Join-Path $PSScriptRoot 'HrLog.ps1')

$d = Read-HrLog $Datei
$n = $d.t.Count
$listeLage = @(); $listeAus = @(); $listeCog = @()
$verworfen = 0

for ($i = 1; $i -lt $n; $i++) {
    $dt = ($d.t[$i] - $d.t[$i - 1]) / 1000.0
    if ($dt -le 0.05 -or $dt -gt 0.3) { continue }
    if ($d.v_mps[$i] -lt $MinSpeedMps) { continue }
    $wahrheit = $d.travel_wit[$i]
    if ([double]::IsNaN($wahrheit) -or $wahrheit -lt -0.5) { $verworfen++; continue }   # -1 = ungueltig
    $rate = [math]::Abs((Wrap180 ($d.att_hdg_deg[$i] - $d.att_hdg_deg[$i - 1]))) / $dt
    if ($MaxRateDegS -lt 900.0 -and $rate -gt $MaxRateDegS) { continue }
    $listeLage += (Wrap180 ($d.att_hdg_deg[$i] - $wahrheit))
    $listeAus += (Wrap180 ($d.az_out[$i] - $wahrheit))
    $listeCog += (Wrap180 ($d.cog_deg[$i] - $wahrheit))
}

Write-Output ("{0}: {1} von {2} Frames mit gueltigem Witness, Rate <= {3:F0} Grad/s, v >= {4:F1} m/s" -f `
    [IO.Path]::GetFileName($Datei), $listeLage.Count, $n, $MaxRateDegS, $MinSpeedMps)
if ($listeLage.Count -lt 15) { Write-Output '  zu wenig Frames fuer eine Aussage.'; return }

foreach ($satz in @(@('LAGE', $listeLage), @('AUSGABE', $listeAus), @('COG', $listeCog))) {
    $name = $satz[0]
    $werte = $satz[1]
    $median = Pct $werte 0.5
    $abw = @()
    foreach ($x in $werte) { $abw += [math]::Abs((Wrap180 ($x - $median))) }
    $ueber5 = 0
    foreach ($x in $abw) { if ($x -gt 5.0) { $ueber5++ } }
    Write-Output ("  {0,-8} Versatz {1,7:F1} Grad | Abweichung p50 {2:F1} p90 {3:F1} p99 {4:F1} Grad | ueber 5 Grad {5:F0} %" -f `
        $name, $median, (Pct $abw 0.5), (Pct $abw 0.9), (Pct $abw 0.99), (100.0 * $ueber5 / $abw.Count))
}
