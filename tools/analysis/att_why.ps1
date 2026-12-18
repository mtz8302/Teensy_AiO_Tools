# att_why.ps1 - WARUM eine Epoche als gestoert galt, ABGELEITET aus den vorhandenen Spalten.
#
# B10.92 (2026-11-07). Bewusst OHNE neue Log-Spalte: die Ursache steckt schon im Log.
# Nachgebaut wird attitudeQualityNow() (HeadingBridge.cpp):
#
#   attQ = 2 (kein Urteil)   wenn das Tor aus ist, kein Dual-Heading da ist, ODER
#                            (kein UNIHEADINGA UND qf == 4)
#   attQ = 1 (gestoert)      wenn headingQuality != 4  ODER  uniHdgStdDev fehlt/zu gross
#                            ODER |baselineDevPct| > baselineTolPct (5 %)
#   attQ = 0 (sauber)        sonst
#
# ACHTUNG, die Falle (kostete am 11-07 eine Fehldeutung): die HR-Spalte att_q ist
# status.attQualGood, und das ist (attQ == 0) ? 1 : 0. Also:
#     att_q =  1  ->  SAUBER
#     att_q =  0  ->  GEDROSSELT
#     att_q = -1  ->  kein Urteil (Tor hat sich enthalten)
# Der Name "attQualGood" passt zum Wert 1, aber intuitiv liest man att_q = 1 als "Problem".
#
# Spalten, die dafuer gebraucht werden (alle vorhanden):
#     qf              = headingQuality des Empfaengers (4 = RTK fix, 5 = float, 0 = ungueltig)
#     uni_hdgsd       = uniHdgStdDevDeg (1-sigma der Loesung)
#     baseline_dev_pct= Abweichung der geloesten Basislinie von der Referenz
#
# Was NICHT ableitbar ist: ob der Basislinien-Test durch das Sicherheitsnetz abgeschaltet
# wurde (status.baselineTestDisabled). Das zeigt sich aber indirekt: Frames mit
# |baseline_dev_pct| > 5 % und att_q = 1 koennen nur so zustande kommen. Genau diese Menge
# gibt das Werkzeug als "Baseline-Klausel abgeschaltet (Sicherheitsnetz)" aus.
#
# Aufruf: powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\analysis\att_why.ps1 -Datei log.txt

param(
    [Parameter(Mandatory = $true)][string]$Datei,
    [double]$BaselineTolPct = 5.0,
    [double]$SdGoodDeg      = 1.0,
    [double]$SdBadDeg       = 2.5
)

Set-Location (Split-Path $PSScriptRoot -Parent) | Out-Null
. (Join-Path $PSScriptRoot 'HrLog.ps1')

$d = Read-HrLog $Datei
$n = $d.t.Count

$gruende = [ordered]@{
    'qf != 4 (headingQuality)'          = 0
    'uniHdgSd fehlt bzw. 0'             = 0
    'uniHdgSd > good (1,0)'             = 0
    'uniHdgSd >= bad (2,5)'             = 0
    'Baseline-Abweichung > Toleranz'    = 0
    'KEINER der bekannten Gruende'      = 0
}
$klassen = [ordered]@{ 'att_q=1 sauber' = 0; 'att_q=0 gedrosselt' = 0; 'att_q=-1 kein Urteil' = 0 }
$netzVerdacht = 0

for ($i = 0; $i -lt $n; $i++) {
    $q   = [int]$d.att_q[$i]
    $qf  = [int]$d.qf[$i]
    $sd  = if ($null -ne $d.uni_hdgsd) { [double]$d.uni_hdgsd[$i] } else { 0.0 }
    $dev = if ($null -ne $d.baseline_dev_pct) { [math]::Abs([double]$d.baseline_dev_pct[$i]) } else { 0.0 }

    if ($q -eq -1) { $klassen['att_q=-1 kein Urteil']++; continue }
    if ($q -eq 1)  { $klassen['att_q=1 sauber']++;
                     if ($dev -gt $BaselineTolPct) { $netzVerdacht++ }
                     continue }

    $klassen['att_q=0 gedrosselt']++
    $traf = $false
    if ($qf -ne 4)                    { $gruende['qf != 4 (headingQuality)']++;        $traf = $true }
    if (-not ($sd -gt 0.0))           { $gruende['uniHdgSd fehlt bzw. 0']++;           $traf = $true }
    if ($sd -gt $SdGoodDeg)           { $gruende['uniHdgSd > good (1,0)']++;           $traf = $true }
    if ($sd -ge $SdBadDeg)            { $gruende['uniHdgSd >= bad (2,5)']++;           $traf = $true }
    if ($dev -gt $BaselineTolPct)     { $gruende['Baseline-Abweichung > Toleranz']++;  $traf = $true }
    if (-not $traf)                   { $gruende['KEINER der bekannten Gruende']++ }
}

$text = [IO.Path]::GetFileName($Datei)
Write-Output ("{0}: {1} Frames   (Toleranz {2:F1} %, Sd good {3:F1}, bad {4:F1})" -f $text, $n, $BaselineTolPct, $SdGoodDeg, $SdBadDeg)
Write-Output ''
Write-Output 'Bewertung (ACHTUNG: att_q = 1 ist SAUBER, 0 ist gedrosselt):'
foreach ($k in $klassen.Keys) { Write-Output ("  {0,-22} {1,5}  {2,4:F0} %" -f $k, $klassen[$k], (100.0 * $klassen[$k] / [Math]::Max(1, $n))) }
Write-Output ''
Write-Output 'Gruende innerhalb der gedrosselten Frames (ein Frame kann mehrere haben):'
foreach ($k in $gruende.Keys) { Write-Output ("  {0,-34} {1,5}" -f $k, $gruende[$k]) }
Write-Output ''
if ($netzVerdacht -gt 0) {
    Write-Output ("Hinweis: {0} Frames sind SAUBER, obwohl die Baseline-Abweichung ueber der Toleranz" -f $netzVerdacht)
    Write-Output '  liegt -> dort war der Basislinien-Test durch das Sicherheitsnetz abgeschaltet.'
}
if ($gruende['KEINER der bekannten Gruende'] -gt 0) {
    Write-Output ("WARNUNG: {0} Frames sind gedrosselt, ohne dass eine bekannte Klausel greift -" -f $gruende['KEINER der bekannten Gruende'])
    Write-Output '  DANN (und nur dann) braucht es eine neue Log-Spalte.'
}
