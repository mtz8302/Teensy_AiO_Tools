# _n1026c.ps1 - Einzelfaelle 10-26: (A) Positions-Ueberschuss in 16-00 nach fixQ,
# (B) Zeitachse von 16-13 um die "heading RE-SEEDED"-Zeilen (VR-Fall).
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'HrLog.ps1')

# ---------------------------------------------------------------- A: 16-00 -------
$fa = Get-ChildItem -Path $Root -File -Filter '2026-10-26 16-00*' | Select-Object -First 1
$d = Read-HrLog $fa.FullName
$la = $d.pub_lat[0] * 0.0174532925
$g = @{}
for ($i = 1; $i -lt $d.n; $i++) {
    if ($d.pub_lat[$i] -eq 0 -or $d.v_mps[$i] -le 0.5) { continue }
    $dd = ($d.t[$i] - $d.t[$i - 1]) / 1000.0
    if ($dd -le 0 -or $dd -gt 5) { continue }
    $dn = ($d.pub_lat[$i] - $d.pub_lat[$i - 1]) * 111320.0
    $de = ($d.pub_lon[$i] - $d.pub_lon[$i - 1]) * 111320.0 * [math]::Cos($la)
    $st = [math]::Sqrt($dn * $dn + $de * $de)
    $r = $st / ($d.v_mps[$i] * $dd)
    $key = 'fixQ' + $(if ($d.fixQ[$i] -ge 4) { '4  ' } else { '<4 ' })
    if (-not $g.ContainsKey($key)) { $g[$key] = @() }
    $g[$key] += $r
}
'=== 16-00: Schritt / (v*dt) - laeuft die publizierte Position schneller als die Geschwindigkeit?'
foreach ($k in ($g.Keys | Sort-Object)) {
    $s = @($g[$k] | Sort-Object)
    '    {0} n={1,5}  p50 {2,5:N3}  p90 {3,5:N3}  p99 {4,5:N3}' -f $k, $s.Count, `
        $s[[int]($s.Count * 0.5)], $s[[int]($s.Count * 0.9)], $s[[int]($s.Count * 0.99)]
}

# ---------------------------------------------------------------- B: 16-13 -------
$fb = Get-ChildItem -Path $Root -File -Filter '2026-10-26 16-13*' | Select-Object -First 1
$raw = [IO.File]::ReadAllText($fb.FullName).Replace('<\r><\n>', "`n")
''
'=== 16-13: die Re-Seed-Ereignisse (Uhrzeit des Logs -> Sekunden seit Boot)'
$evs = @()
foreach ($m in [regex]::Matches($raw, '\[(\d+):(\d+):(\d+\.\d+)\] WARN/GNSS: HeadingBridge: heading RE-SEEDED by ([\d\.]+) deg \(was ([\d\.]+), attitude ([\d\.]+) deg')) {
    $sec = [int]$m.Groups[1].Value * 3600 + [int]$m.Groups[2].Value * 60 + [double]$m.Groups[3].Value
    $evs += [pscustomobject]@{ sec = $sec; d = [double]$m.Groups[4].Value; was = [double]$m.Groups[5].Value; att = [double]$m.Groups[6].Value }
}
'    Anzahl RE-SEEDED: {0}  |  erster bei {1:N1} s, letzter bei {2:N1} s' -f $evs.Count, $evs[0].sec, $evs[$evs.Count - 1].sec
'    Korrekturen: ' + (($evs | Group-Object { [int]$_.d } | Sort-Object Count -Descending | Select-Object -First 6 | ForEach-Object { '{0} Grad x{1}' -f $_.Name, $_.Count }) -join ', ')
''
'=== 16-13: Zeitachse (jeder 10. Satz) - rev/dirchg/Quelle/Kurse'
'      t[s]   v   rev dirchg src  travel  az_out    psi    f2f   slip  antL antH nmea'
$db = Read-HrLog $fb.FullName
for ($i = 0; $i -lt $db.n; $i += 10) {
    $mark = ''
    foreach ($e in $evs) { if ([math]::Abs($e.sec - $db.t[$i] / 1000.0) -lt 0.55) { $mark = ' <== RE-SEED'; break } }
    '    {0,7:N1} {1,4:N1}  {2,2}   {3,2}    {4,2}  {5,6:N1} {6,6:N1} {7,6:N1} {8,6:N1} {9,6:N1} {10,4:N1} {11,4:N1} {12,5:N2}{13}' -f `
        ($db.t[$i] / 1000.0), $db.v_mps[$i], $db.rev[$i], $db.dirchg[$i], $db.az_src[$i], `
        $db.travel[$i], $db.az_out[$i], $db.psi_deg[$i], $db.f2f_deg[$i], $db.slip_deg[$i], `
        $db.ant_lead[$i], $db.art_half[$i], $db.nmea_dif[$i], $mark
}
