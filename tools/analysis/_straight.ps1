param([string]$Match = '2026-10-04', [double]$MinV = 2.0, [double]$MaxRate = 0.7, [double]$MaxWheel = 1.5, [double]$MinSegS = 0.8)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src', 'roll_susp')
$mm = 111320.0
function Col($arr, [int]$i) { if ($null -eq $arr) { return [double]::NaN }; return [double]$arr[$i] }
# =================================================================================
# _straight.ps1 - DIE GERADEAUSFAHRT SICHTBAR MACHEN (Operator 2026-10-05: "ein Fehler
# in engen Kurven ist nicht das Problem, sondern wir sehen die Geradeausfahrt nicht").
#
# "Geradeaus" wird NICHT aus dem Lenkwinkel abgeleitet (der ist die zu pruefende
# Groesse), sondern aus den unabhaengigen Zeugen:
#     |Rate(COG)|  < MaxRate   (COG = eigene Doppler-Richtung des Empfaengers)
#     |Rate(HPR)|  < MaxRate   (Dual-Heading, laut Operator die Wahrheit bei gutem Empfang)
#     v >= MinV, |wheel| <= MaxWheel
# Frames werden zu Segmenten (Luecken <= 0,3 s) von mindestens MinSegS Laenge.
#
# Ausgegeben je Segment:
#     cog-psi   = die Schraeglage, die AgOpenGPS sieht (cog ist die Fahrtrichtung)
#     psi_att   = psi minus lageabgeleitetem Karosseriekurs (muss ~0 sein)
#     att-cog   = Montageversatz (soll -88,2 sein; andert er sich, ist die Attitude falsch)
#     d(psi_att) gegen das VORIGE Segment = der Sprung, der beim Geradeausfahren entstand
# =================================================================================
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 300) { continue }
    $n = $d.n; $t0 = $d.t_ms[0]

    $ok = New-Object bool[] $n
    $crs = New-Object double[] $n          # Kurs ueber ~1 s aus den POSITIONEN
    $j2 = 1
    for ($k = 0; $k -lt $n; $k++) {
        if ($j2 -le $k) { $j2 = $k + 1 }
        while (($j2 -lt $n) -and (($d.t_ms[$j2] - $d.t_ms[$k]) -lt 1000)) { $j2++ }
        if ($j2 -ge $n) { $crs[$k] = [double]::NaN; continue }
        $latk = Col $d.lat $k
        if ([math]::Abs($latk) -lt 1.0) { $crs[$k] = [double]::NaN; continue }   # vor dem ersten Fix
        $clk = [math]::Cos($latk * [math]::PI / 180)   # PRO FRAME (lat[0] ist 0 vor dem Fix!)
        $dn = ((Col $d.lat $j2) - $latk) * $mm
        $de = ((Col $d.lon $j2) - (Col $d.lon $k)) * $mm * $clk
        $crs[$k] = Wrap360 ([math]::Atan2($de, $dn) * 180 / [math]::PI)
    }
    for ($k = 10; $k -lt ($n - 10); $k++) {
        if ($d.rev[$k] -ne 0) { continue }
        if ((Col $d.v_mps $k) -lt $MinV) { continue }
        if ([math]::Abs((Col $d.wheel_deg $k)) -gt $MaxWheel) { continue }
        if (($crs[$k] -ne $crs[$k]) -or ($crs[$k - 10] -ne $crs[$k - 10])) { continue }
        # Kursaenderung pro Sekunde aus den POSITIONEN: das rezeptionsrobuste Kriterium
        # (die relative Lage der Fixes zueinander ist auch ohne RTK gut - Operator 2026-10-05)
        $chg = Wrap180 ($crs[$k] - $crs[$k - 10])
        if ([math]::Abs($chg) -gt $MaxRate) { continue }     # MaxRate hier in Grad PRO SEKUNDE
        $ok[$k] = $true
    }

    ''; '================ {0}   ({1} Frames, geradeaus aus den POSITIONEN: Kursaenderung/Sekunde < {2} Grad, v >= {3}, |wheel| <= {4})' -f `
        $f.Name, $n, $MaxRate, $MinV, $MaxWheel
    # Segmente bilden (Luecken <= 3 Frames = 0,3 s erlaubt)
    $segs = New-Object System.Collections.Generic.List[object]
    $k0 = -1; $kLast = -1
    for ($k = 0; $k -lt $n; $k++) {
        if ($ok[$k]) {
            if ($k0 -lt 0) { $k0 = $k }
            $kLast = $k
        } elseif ($k0 -ge 0 -and (($k - $kLast) -gt 3)) {
            $segs.Add(@($k0, $kLast)); $k0 = -1
        }
    }
    if ($k0 -ge 0) { $segs.Add(@($k0, $kLast)) }
    '     {0,8} {1,5} {2,5} {3,7} {4,9} {5,9} {6,8} {7,8} {8,10} {9,5}  {10}' -f 't_from', 'dur', 'v', 'wheel', 'cog-psi', 'psi-crs', 'psi_att', 'att-cog', 'd psi_att', 'att%', 'state/src'
    $prev = [double]::NaN; $lCog = New-Object System.Collections.Generic.List[double]
    $lAtt = New-Object System.Collections.Generic.List[double]
    $lPatt = New-Object System.Collections.Generic.List[double]
    $lSpr = New-Object System.Collections.Generic.List[double]
    $lastT = [double]::NaN
    foreach ($s in $segs) {
        $a = $s[0]; $b = $s[1]
        $dur = ($d.t_ms[$b] - $d.t_ms[$a]) / 1000.0
        if ($dur -lt $MinSegS) { continue }
        $sv = New-Object System.Collections.Generic.List[double]; $sw = New-Object System.Collections.Generic.List[double]
        $sc = New-Object System.Collections.Generic.List[double]; $sp = New-Object System.Collections.Generic.List[double]
        $sa = New-Object System.Collections.Generic.List[double]; $mix = @{}
        $sc2 = New-Object System.Collections.Generic.List[double]; $nAtt = 0; $nT = 0
        for ($k = $a; $k -le $b; $k++) {
            if (-not $ok[$k]) { continue }
            $nT++
            $sv.Add((Col $d.v_mps $k)); $sw.Add((Col $d.wheel_deg $k))
            $sc.Add((Wrap180 ((Col $d.cog_deg $k) - (Col $d.psi_deg $k))))
            if (($crs[$k] -eq $crs[$k])) { $sc2.Add((Wrap180 ((Col $d.psi_deg $k) - $crs[$k]))) }
            if ((Col $d.att_hdg_deg $k) -gt 0.001) { $nAtt++ }
            $pa = Col $d.psi_att $k; if ($pa -eq $pa) { $sp.Add($pa) }
            $sa.Add((Wrap180 ((Col $d.att_hdg_deg $k) - (Col $d.cog_deg $k))))
            $x = ('{0}/{1}' -f [string]$d.str.state[$k], [string]$d.str.src[$k])
            if ($mix.ContainsKey($x)) { $mix[$x]++ } else { $mix[$x] = 1 }
        }
        $pc = (Pct $sc 0.5); $pp = (Pct $sp 0.5)
        $lCog.Add($pc); $lAtt.Add((Pct $sa 0.5)); if ($pp -eq $pp) { $lPatt.Add($pp) }
        $dp = [double]::NaN
        if ($prev -eq $prev -and $pp -eq $pp) { $dp = $pp - $prev; $lSpr.Add($dp) }
        $prev = $pp
        $mmix = (($mix.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { $_.Key }) -join ' ')
        '     {0,8:N1} {1,5:N1} {2,5:N2} {3,7:N2} {4,9:N2} {5,9:N2} {6,8:N2} {7,8:N2} {8,10:N2} {9,4:N0}%  {10}' -f `
            (($d.t_ms[$a] - $t0) / 1000.0), $dur, (Pct $sv 0.5), (Pct $sw 0.5), $pc, (Pct $sc2 0.5), $pp, (Pct $sa 0.5), $dp, `
            (100.0 * $nAtt / [math]::Max(1, $nT)), $mmix
        $lastT = ($d.t_ms[$a] - $t0) / 1000.0
    }
    if ($lCog.Count -lt 2) { '     (keine Geradeaus-Segmente)' ; continue }
    $sd = [math]::Sqrt((($lCog | ForEach-Object { $x = $_ - (Pct $lCog 0.5); $x * $x }) | Measure-Object -Average).Average)
    '   Uebersicht: {0} Segmente   cog-psi p50 {1:N2}  sd {2:N2}  min {3:N2}  max {4:N2}   psi_att p50 {5:N2}   att-cog p50 {6:N2} (= Montageversatz)' -f `
        $lPatt.Count, (Pct $lCog 0.5), $sd, (($lCog | Measure-Object -Minimum).Minimum), (($lCog | Measure-Object -Maximum).Maximum), `
        (Pct $lPatt 0.5), (Pct $lAtt 0.5)
    '   groesster Sprung zwischen zwei Geradeaus-Segmenten: {0:N2} Grad (psi_att)', (($lSpr | Sort-Object { -[math]::Abs($_) } | Select-Object -First 1))
}
