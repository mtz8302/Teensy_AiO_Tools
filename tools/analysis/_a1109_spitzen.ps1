# _a1109_spitzen.ps1 - 2026-11-09. WELCHER PFAD erzeugt die Heading-Spitzen?
#
# Ausgangslage: das Replay hat gezeigt, dass ein Median auf der ROH-Lage die p99-Spitzen der
# Ausgabe NICHT entfernt (Rate p99 bleibt 29 Grad/s, B11.18). Also entstehen sie in der Bridge.
# Dieses Werkzeug beantwortet: fallen sie mit einem Zustands-/Quellenwechsel zusammen?
#
# Je Spitze (|d az_out|/dt > Schwelle, nur Fahreframes) wird ein Fenster von -3...+2 Frames
# daraufhin geprueft:
#   src gewechselt        (att / cog / fix2fix / deadreck / ...)
#   state gewechselt      (LIVE / COAST / BRIDGE / DEADRECKON)
#   hdg_res gestiegen     (Heading-Re-Seed: "der Zustand war >120 Grad falsch")
#   dir_veto gestiegen    (Umkehr abgelehnt)
#   out_snap gewechselt   (0 = Residual ratenbegrenzt, 1 = durchgeschlagen, 2 = kein Residual)
#   att_q gewechselt      (Qualitaetsurteil der Epoche)
#   rohe Lage gesprungen  (|d att|/dt > 20 Grad/s)
#   NICHTS davon          -> dann kommt die Spitze aus Ring/Projektion/Vorhalt
#
# Spalten (0-basiert, gegen HR_HDR geprueft): 0 t | 3 v | 5 att | 11 psi | 14 src | 15 state
#   48 az_out | 62 travel | 67 hdg_res | 68 dir_veto | 75 roll_src | 91 att_q | 92 out_snap
param(
    [string]$Filter = '2026-11-09*.txt',
    [double]$ThrDegS = 10.0,
    [int]$Top = 8
)
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }

foreach ($f in @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $t = New-Object System.Collections.Generic.List[double]
    $v = New-Object System.Collections.Generic.List[double]
    $az = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]
    $ps = New-Object System.Collections.Generic.List[double]
    $tr = New-Object System.Collections.Generic.List[double]
    $src = New-Object System.Collections.Generic.List[string]
    $st = New-Object System.Collections.Generic.List[string]
    $aq = New-Object System.Collections.Generic.List[double]
    $sn = New-Object System.Collections.Generic.List[double]
    $res = New-Object System.Collections.Generic.List[double]
    $veto = New-Object System.Collections.Generic.List[double]
    foreach ($m in $rows) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { continue }
        $t.Add((N $p[0])); $v.Add((N $p[3])); $at.Add((N $p[5])); $ps.Add((N $p[11]))
        $src.Add($p[14].Trim()); $st.Add($p[15].Trim()); $az.Add((N $p[48])); $tr.Add((N $p[62]))
        $res.Add((N $p[67])); $veto.Add((N $p[68])); $aq.Add((N $p[91])); $sn.Add((N $p[92]))
    }
    $n = $t.Count
    if ($n -lt 300) { continue }

    # Rate je Frame (nur Fahreframes, dt 0.02...0.5 s)
    $rate = New-Object double[] $n
    for ($k = 1; $k -lt $n; $k++) {
        $rate[$k] = [double]::NaN
        $dt = ($t[$k] - $t[$k - 1]) / 1000.0
        if ($dt -lt 0.02 -or $dt -gt 0.5) { continue }
        if (-not ($v[$k] -gt 0.05) -or -not ($v[$k - 1] -gt 0.05)) { continue }
        if (($az[$k] -ne $az[$k]) -or ($az[$k - 1] -ne $az[$k - 1])) { continue }
        $rate[$k] = [math]::Abs((W ($az[$k] - $az[$k - 1]))) / $dt
    }

    # BASISRATE (Kontrollgroesse, 2026-11-09 nachgetragen): wie oft tritt der Umstand
    # UNABHAENGIG von einer Spitze auf? Nur der Vergleich Spitze/Basis macht die Zahlen lesbar.
    $baseTot = 0; $baseVeto = 0; $baseSnap = 0
    for ($k = 4; $k -lt $n; $k++) {
        if (-not ($v[$k] -gt 0.05)) { continue }
        $baseTot++
        if (($veto[$k] -eq $veto[$k]) -and ($veto[$k - 3] -eq $veto[$k - 3]) -and ($veto[$k] -gt $veto[$k - 3])) { $baseVeto++ }
        if ($sn[$k] -ne $sn[$k - 1]) { $baseSnap++ }
    }    # Spitzen gruppieren: eine Episode = Spitzen, die < 0,5 s auseinanderliegen (nur das Maximum zaehlt)
    $epi = New-Object System.Collections.Generic.List[object]
    $k = 1
    while ($k -lt $n) {
        if (($rate[$k] -eq $rate[$k]) -and ($rate[$k] -gt $ThrDegS)) {
            $kMax = $k; $j = $k
            while (($j -lt ($n - 1)) -and (($rate[$j + 1] -eq $rate[$j + 1]) -or (($rate[$j + 1] -ne $rate[$j + 1]) -and (($t[$j + 1] - $t[$kMax]) -lt 300)))) {
                if (($rate[$j + 1] -eq $rate[$j + 1]) -and ($rate[$j + 1] -gt $rate[$kMax])) { $kMax = $j + 1 }
                if ($rate[$j + 1] -eq $rate[$j + 1] -and (($t[$j + 1] - $t[$kMax]) -gt 500)) { break }
                $j++
            }
            $epi.Add([pscustomobject]@{ k = $kMax; r = $rate[$kMax] })
            $k = $j + 1
        } else { $k++ }
    }

    # ---- Zuordnung der Gruende
    $cnt = [ordered]@{
        'src gewechselt'          = 0
        'state gewechselt'        = 0
        'hdg_res gestiegen'       = 0
        'dir_veto gestiegen'      = 0
        'out_snap gewechselt'     = 0
        'att_q gewechselt'        = 0
        'rohe Lage gesprungen'    = 0
        'NICHTS davon'            = 0
    }
    $rates = New-Object System.Collections.Generic.List[double]
    $rowsOut = New-Object System.Collections.Generic.List[object]
    foreach ($e in $epi) {
        $k = $e.k
        $rates.Add($e.r)
        $a = [Math]::Max(1, $k - 3); $b = [Math]::Min($n - 1, $k + 2)
        $hitS = $false; $hitSt = $false; $hitR = $false; $hitV = $false; $hitN = $false; $hitA = $false; $hitAtt = $false
        for ($q = $a; $q -le $b; $q++) {
            if ($q -gt 0) {
                if ($src[$q] -ne $src[$q - 1]) { $hitS = $true }
                if ($st[$q] -ne $st[$q - 1]) { $hitSt = $true }
                if ($sn[$q] -ne $sn[$q - 1]) { $hitN = $true }
                if ($aq[$q] -ne $aq[$q - 1]) { $hitA = $true }
            }
            if (($q -gt 3) -and ($res[$q] -eq $res[$q]) -and ($res[$q - 3] -eq $res[$q - 3]) -and ($res[$q] -gt $res[$q - 3])) { $hitR = $true }
            if (($q -gt 3) -and ($veto[$q] -eq $veto[$q]) -and ($veto[$q - 3] -eq $veto[$q - 3]) -and ($veto[$q] -gt $veto[$q - 3])) { $hitV = $true }
            if (($q -gt 0) -and ($at[$q] -eq $at[$q]) -and ($at[$q - 1] -eq $at[$q - 1])) {
                $dtq = ($t[$q] - $t[$q - 1]) / 1000.0
                if ($dtq -gt 0.02 -and ([math]::Abs((W ($at[$q] - $at[$q - 1]))) / $dtq) -gt 20.0) { $hitAtt = $true }
            }
        }
        if ($hitS)   { $cnt['src gewechselt']++ }
        if ($hitSt)  { $cnt['state gewechselt']++ }
        if ($hitR)   { $cnt['hdg_res gestiegen']++ }
        if ($hitV)   { $cnt['dir_veto gestiegen']++ }
        if ($hitN)   { $cnt['out_snap gewechselt']++ }
        if ($hitA)   { $cnt['att_q gewechselt']++ }
        if ($hitAtt) { $cnt['rohe Lage gesprungen']++ }
        if (-not ($hitS -or $hitSt -or $hitR -or $hitV -or $hitN -or $hitA -or $hitAtt)) { $cnt['NICHTS davon']++ }
        $rowsOut.Add([pscustomobject]@{ t = $t[$k]; r = $e.r; src = $src[$k]; st = $st[$k]; aq = $aq[$k]; sn = $sn[$k]; az = $az[$k]; at = $at[$k]; ps = $ps[$k]; tr = $tr[$k] })
    }

    ''
    '=== {0}   (Fahreframes {1}, Spitzen > {2:N0} Grad/s: {3})' -f $f.Name, $n, $ThrDegS, $epi.Count
    if ($epi.Count -eq 0) { '   keine Spitzen' ; continue }
    '   Basisrate (alle Fahreframes): dir_veto-Anstieg {0:N1} % | out_snap-Wechsel {1:N1} % von {2}' -f (100.0*$baseVeto/[Math]::Max(1,$baseTot)), (100.0*$baseSnap/[Math]::Max(1,$baseTot)), $baseTot
'   Spitzenrate: p50 {0:N1} p90 {1:N1} max {2:N0} Grad/s' -f (P $rates 0.5), (P $rates 0.9), (P $rates 1.0)
    '   {0,-24} {1,7} {2,8}' -f 'Begleitumstand (-3...+2 Frames)', 'Anzahl', 'Anteil'
    foreach ($key in $cnt.Keys) {
        '   {0,-24} {1,7} {2,7:N0} %' -f $key, $cnt[$key], (100.0 * $cnt[$key] / [Math]::Max(1, $epi.Count))
    }
    '   --- die {0} groessten Spitzen' -f $Top
    '   {0,9} {1,6} {2,-11} {3,-5} {4,3} {5,3} {6,8} {7,8} {8,7} {9,8}' -f 't[s]', 'Grad/s', 'src', 'state', 'aq', 'sn', 'az_out', 'att', 'psi', 'travel'
    foreach ($r in @($rowsOut | Sort-Object { -$_.r } | Select-Object -First $Top)) {
        '   {0,9:N1} {1,6:N0} {2,-11} {3,-5} {4,3:N0} {5,3:N0} {6,8:N1} {7,8:N1} {8,7:N1} {9,8:N1}' -f `
            ($r.t / 1000.0), $r.r, $r.src, $r.st, $r.aq, $r.sn, $r.az, $r.at, $r.ps, $r.tr
    }
}
