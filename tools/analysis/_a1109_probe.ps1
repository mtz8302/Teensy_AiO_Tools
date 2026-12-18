# _a1109_probe.ps1 - 2026-11-09. Nur Grunddaten je Log: Frames, Dauer, Tempo, Spaltenzahl.
# Frage: kommen die neuen Feld-Logs mit dem gemeinsamen Leser ueberhaupt herein (kein HR_HDR
# im Kopf, Spaltenzahl evtl. neu)?  Spalten: t_ms, v_mps, qf.
param([string]$Filter = '2026-11-09*.txt')
Set-Location (Split-Path $PSScriptRoot -Parent) | Out-Null
. (Join-Path $PSScriptRoot 'HrLog.ps1')

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$files = Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name
"{0,-64} {1,7} {2,8} {3,7} {4,7} {5,6}" -f 'Log', 'Frames', 'Dauer_s', 'v_p50', 'v_p90', 'Spalten'
foreach ($f in $files) {
    try { $d = Read-HrLog $f.FullName } catch { "{0,-64} FEHLER: {1}" -f $f.Name, $_.Exception.Message; continue }
    $n = $d.t.Count
    $dur = if ($n -gt 1) { ($d.t[$n - 1] - $d.t[0]) / 1000.0 } else { 0 }
    "{0,-64} {1,7} {2,8:N1} {3,7:N2} {4,7:N2} {5,6}" -f $f.Name, $n, $dur, (Pct $d.v_mps 0.5), (Pct $d.v_mps 0.9), ($d.names.Count - 1)
}
