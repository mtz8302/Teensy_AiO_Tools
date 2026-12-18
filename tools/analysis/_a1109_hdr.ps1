# _a1109_hdr.ps1 - 2026-11-09. Spaltenzuordnung PRUEFEN, bevor irgendetwas ausgewertet wird.
# Vergleicht den HR_HDR eines Logs mit HR_HDR.current.txt und zeigt, was die alten Werkzeuge
# (_l1010.ps1) unter ihren FESTEN Indizes tatsaechlich treffen.
param([string]$Log = '2026-11-09 Knicklenker 0 Hof.txt')
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$p = Join-Path $root $Log
$t = [IO.File]::ReadAllText($p)
$i = $t.IndexOf('HR_HDR,')
if ($i -lt 0) { throw "kein HR_HDR in $Log" }
$j = $t.IndexOf('<', $i)
$hdrLog = $t.Substring($i, $j - $i).Split(',')

$ref = @()
foreach ($ln in [IO.File]::ReadAllLines((Join-Path $PSScriptRoot 'HR_HDR.current.txt'))) {
    $x = $ln.Trim(); if ($x.Length -gt 0) { $ref += $x }
}

"Log-Kopf: {0} Tokens (davon {1} Werte)" -f $hdrLog.Count, ($hdrLog.Count - 1)
"HR_HDR.current.txt: {0} Namen" -f $ref.Count
''
'--- Namensvergleich ab Index 0 (HR-Zeile ohne "HR,") ---'
'{0,4} {1,-20} {2,-20} {3}' -f 'idx', 'Log-Header', 'current.txt', ''
$max = [Math]::Max($hdrLog.Count - 1, $ref.Count - 1)
for ($k = 0; $k -le $max; $k++) {
    $a = if ($k + 1 -lt $hdrLog.Count) { $hdrLog[$k + 1] } else { '--' }
    $b = if ($k + 1 -lt $ref.Count) { $ref[$k + 1] } else { '--' }
    $mark = if ($a -ne $b) { '  <<< ABWEICHUNG' } else { '' }
    if ($mark -or $k -lt 3) { '{0,4} {1,-20} {2,-20} {3}' -f $k, $a, $b, $mark }
}
''
'--- Was _l1010.ps1 unter seinen festen Indizes trifft ---'
$map = [ordered]@{ 3='v_mps'; 5='att_hdg'; 6='roll'; 11='psi'; 14='src'; 15='state'; 21='mount'; 24='baseline_m'; 25='base_dev%'; 40='pos_sigma'; 47='roll_bridge'; 48='az_out'; 52='sc_b'; 55='yr'; 56='wq'; 57='hdop'; 58='psi_att'; 62='travel'; 65='publim'; 73='imu_roll'; 75='roll_src'; 89='uni_hdgsd'; 91='att_q' }
foreach ($k in $map.Keys) {
    $a = if ($k + 1 -lt $hdrLog.Count) { $hdrLog[$k + 1] } else { '--' }
    '{0,4} erwartet {1,-12} -> im Log steht {2}' -f $k, $map[$k], $a
}
