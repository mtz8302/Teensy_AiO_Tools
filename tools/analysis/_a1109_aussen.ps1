# _a1109_aussen.ps1 - 2026-11-09. AUSSREISSER-FILTER auf der ROHEN Dual-Lage pruefen.
#
# Warum hier und nicht im Simulator: die Stellschrauben, die im Sim ohne Rebuild erreichbar sind
# (Boxcar, Zaun, A10, Residual), wirken alle auf der AUSGABE - gemessen 11-09:
#   Boxcar 300->900 ms : Rate p90 11 -> 9, p99 bleibt 29   (Spitzen unberuehrt)
#   Zaun k=0.5         : Rate p90 11 -> 2, aber Treue p95 8,6 -> 30,8 Grad  (glatt, aber falsch)
# Was hilft, muss die SPITZEN entfernen, bevor sie in die Ausgabe kommen. Das testet dieses
# Werkzeug auf der Rohmessung (att_hdg_deg) - unabhaengig von der Bridge, also gueltig fuer
# BEIDE Fahrzeugtypen (die Dual-Antenne ist bei beiden dieselbe).
#
# Varianten: roh | med5 (zentriert, 200 ms) | tor (Sprungtor mit PHYSIKALISCHER Grenze)
#            tor+ema | ema
# Metriken: Rate p50/p90/p99 (Ziel p99 <= 1), Treue sd/p95 gegen den Positionskurs,
#           p99 der Abweichung (Kurvenverlust schlaegt dort zu)
param(
    [string]$Filter = '2026-11-09*PP*',
    [double]$EmaTauS = 0.2,
    [double]$JumpBaseDegS = 8.0,
    [double]$JumpPerMps = 25.0
)
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Sd($l) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -lt 5) { return [double]::NaN }; $m = ($a | Measure-Object -Average).Average; $s = 0.0; foreach ($x in $a) { $s += ($x - $m) * ($x - $m) }; return [math]::Sqrt($s / ($a.Count - 1)) }
$mm = 111320.0

foreach ($f in @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $t = New-Object System.Collections.Generic.List[double]
    $v = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]
    $lat = New-Object System.Collections.Generic.List[double]
    $lon = New-Object System.Collections.Generic.List[double]
    foreach ($m in $rows) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { continue }
        $t.Add((N $p[0])); $v.Add((N $p[3])); $at.Add((N $p[5]))
        $lat.Add((N $p[1])); $lon.Add((N $p[2]))
    }
    $n = $t.Count
    if ($n -lt 300) { continue }

    $crs = New-Object double[] $n; $j2 = 1
    for ($k = 0; $k -lt $n; $k++) {
        if ($j2 -le $k) { $j2 = $k + 1 }
        while (($j2 -lt $n) -and (($t[$j2] - $t[$k]) -lt 1000)) { $j2++ }
        if (($j2 -ge $n) -or ([math]::Abs($lat[$k]) -lt 1.0)) { $crs[$k] = [double]::NaN; continue }
        $cl = [math]::Cos($lat[$k] * [math]::PI / 180)
        $crs[$k] = [math]::Atan2((($lon[$j2] - $lon[$k]) * $mm * $cl), (($lat[$j2] - $lat[$k]) * $mm)) * 180 / [math]::PI
    }

    $var = [ordered]@{}
    $var['roh'] = @($at)
    $m5 = New-Object double[] $n
    for ($k = 0; $k -lt $n; $k++) {
        $s = New-Object System.Collections.Generic.List[double]
        for ($q = $k - 2; $q -le $k + 2; $q++) { if ($q -ge 0 -and $q -lt $n) { $x = $at[$q]; if ($x -eq $x) { $s.Add($x) } } }
        if ($s.Count -eq 0) { $m5[$k] = [double]::NaN; continue }
        $u = New-Object double[] $s.Count; for ($i = 0; $i -lt $s.Count; $i++) { $u[$i] = $s[$i] }
        [Array]::Sort($u); $m5[$k] = $u[[int]($u.Count / 2)]
    }
    $var['med5'] = $m5
    $tor = New-Object double[] $n
    $last = [double]::NaN; $nJump = 0
    for ($k = 0; $k -lt $n; $k++) {
        $x = $at[$k]
        if ($x -ne $x) { $tor[$k] = $last; continue }
        if ($last -ne $last) { $last = $x; $tor[$k] = $x; continue }
        $dt = 0.1; if ($k -gt 0) { $dt = ($t[$k] - $t[$k - 1]) / 1000.0 }; if ($dt -lt 0.02 -or $dt -gt 0.5) { $dt = 0.1 }
        $lim = $JumpBaseDegS + $JumpPerMps * [Math]::Max(0.0, $v[$k])
        $d = W ($x - $last)
        if ([math]::Abs($d) -gt ($lim * $dt + 3.0)) {
            # NICHT einfrieren (Kaskade!): die Ausgabe mit der ERLAUBTEN Rate nachfuehren,
            # sonst bleibt der Wert stehen, waehrend das Signal weiterlaeuft, und die
            # Differenz zum alten Referenzwert waechst immer weiter (gemessen: 46 % Treffer).
            $nJump++
            $step = $lim * $dt
            if ($step -gt [math]::Abs($d)) { $step = [math]::Abs($d) }
            $tor[$k] = W ($last + [Math]::Sign($d) * $step)
            $last = $tor[$k]
        }
        else { $last = $x; $tor[$k] = $x }
    }
    $var['tor'] = $tor
    $te = New-Object double[] $n; $em = New-Object double[] $n
    $s1 = [double]::NaN; $s2 = [double]::NaN
    for ($k = 0; $k -lt $n; $k++) {
        $dt = 0.1; if ($k -gt 0) { $dt = ($t[$k] - $t[$k - 1]) / 1000.0 }; if ($dt -lt 0.02 -or $dt -gt 0.5) { $dt = 0.1 }
        $a = $dt / $EmaTauS; if ($a -gt 1) { $a = 1 }
        if ($s1 -ne $s1) { $s1 = $tor[$k] } elseif ($tor[$k] -eq $tor[$k]) { $s1 = W ($s1 + $a * (W ($tor[$k] - $s1))) }
        $te[$k] = $s1
        if ($s2 -ne $s2) { $s2 = $at[$k] } elseif ($at[$k] -eq $at[$k]) { $s2 = W ($s2 + $a * (W ($at[$k] - $s2))) }
        $em[$k] = $s2
    }
    $var['tor+ema'] = $te
    $var['ema'] = $em

    ''
    '=== {0}   Frames {1}   (Tor {2:N0} + {3:N0}*v Grad/s + 3 Grad Toleranz, EMA {4:N1} s, Sprungtreffer {5})' -f $f.Name, $n, $JumpBaseDegS, $JumpPerMps, $EmaTauS, $nJump
    '   {0,-9} {1,7} {2,6} {3,6} {4,6} {5,7} {6,9} {7,9} {8,9}' -f 'Variante', 'n', 'R50', 'R90', 'R99', '>1/s %', 'Treue sd', 'Treue p95', 'Treue p99'
    foreach ($name in $var.Keys) {
        $sig = $var[$name]
        $r = New-Object System.Collections.Generic.List[double]
        $dif = New-Object System.Collections.Generic.List[double]
        for ($k = 1; $k -lt $n; $k++) {
            $dt = ($t[$k] - $t[$k - 1]) / 1000.0
            if ($dt -lt 0.02 -or $dt -gt 0.5) { continue }
            if (-not ($v[$k] -gt 0.3) -or -not ($v[$k - 1] -gt 0.3)) { continue }
            if (($sig[$k] -eq $sig[$k]) -and ($sig[$k - 1] -eq $sig[$k - 1])) { $r.Add([math]::Abs((W ($sig[$k] - $sig[$k - 1]))) / $dt) }
        }
        for ($k = 0; $k -lt $n; $k++) {
            if (($v[$k] -lt 2.0) -or ($sig[$k] -ne $sig[$k]) -or ($crs[$k] -ne $crs[$k])) { continue }
            $dif.Add((W ($sig[$k] - $crs[$k])))
        }
        $off = P $dif 0.5
        $dev = New-Object System.Collections.Generic.List[double]
        foreach ($x in $dif) { $dev.Add([math]::Abs($x - $off)) }
        '   {0,-9} {1,7} {2,6:N1} {3,6:N1} {4,6:N1} {5,7:N0} {6,9:N2} {7,9:N2} {8,9:N1}' -f `
            $name, $dev.Count, (P $r 0.5), (P $r 0.9), (P $r 0.99), (100.0 * (@($r | Where-Object { $_ -gt 1.0 }).Count) / [Math]::Max(1, $r.Count)), (Sd $dev), (P $dev 0.95), (P $dev 0.99)
    }
}
