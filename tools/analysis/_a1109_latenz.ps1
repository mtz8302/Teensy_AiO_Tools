# _a1109_latenz.ps1 - 2026-11-09. Wie viel Kurve kostet ein Median-Fenster?
#
# Betreiber: "so waehlen, dass kurven noch zuegig nachziehen. Ist auf der geraden oder leichten
# kurven die lenkantwort dann noch reaktiv genug?"
#
# Gemessen wird der NACHLAUF des gefilterten Signals gegenueber dem Rohsignal, und zwar GETRENNT
# nach Kurvenstaerke (aus dem Positionskurs = unabhaengiger Zeuge):
#     Gerade        |omega| < 3 Grad/s
#     leichte Kurve 3...10 Grad/s
#     enge Kurve    > 10 Grad/s
# Der Nachlauf in Grad ist direkt der Fehler, den AOG als Schraeglage sieht; in Millisekunden
# umgerechnet (Nachlauf / omega) ist er die Gruppenlaufzeit des Filters.
param([string]$Filter = '2026-11-09*.txt')
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }
function Md($l) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -eq 0) { return [double]::NaN }; return ($a | Measure-Object -Average).Average }
$mm = 111320.0

# Median-Varianten: kausal (N Frames Verzoegerung: (N-1)/2) und zentriert
$windows = @(3, 5, 7)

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

    # Kurs und Kursrate aus den Positionen (1-s-Basis, dann 1-s-Ableitung)
    $crs = New-Object double[] $n; $j2 = 1
    for ($k = 0; $k -lt $n; $k++) {
        if ($j2 -le $k) { $j2 = $k + 1 }
        while (($j2 -lt $n) -and (($t[$j2] - $t[$k]) -lt 1000)) { $j2++ }
        if (($j2 -ge $n) -or ([math]::Abs($lat[$k]) -lt 1.0)) { $crs[$k] = [double]::NaN; continue }
        $cl = [math]::Cos($lat[$k] * [math]::PI / 180)
        $crs[$k] = [math]::Atan2((($lon[$j2] - $lon[$k]) * $mm * $cl), (($lat[$j2] - $lat[$k]) * $mm)) * 180 / [math]::PI
    }

    ''
    '=== {0}' -f $f.Name
    '   {0,-10} {1,12} {2,10} {3,10} {4,12}' -f 'Fenster', 'Gerade', 'leicht', 'eng', 'Nachlauf ms'
    foreach ($W in $windows) {
        $h = [int](($W - 1) / 2)
        $lagG = New-Object System.Collections.Generic.List[double]
        $lagL = New-Object System.Collections.Generic.List[double]
        $lagE = New-Object System.Collections.Generic.List[double]
        $msL = New-Object System.Collections.Generic.List[double]
        for ($k = $h; $k -lt ($n - $h); $k++) {
            if (-not ($v[$k] -gt 1.0)) { continue }
            if (($at[$k] -ne $at[$k]) -or ($crs[$k] -ne $crs[$k])) { continue }
            if (($crs[$k] -ne $crs[$k]) -or ($crs[$k - $h] -ne $crs[$k - $h])) { continue }
            # Median ueber das Fenster (zentriert um k-h, damit KAUSAL: die Ausgabe kennt nur die Vergangenheit)
            $s = New-Object System.Collections.Generic.List[double]
            for ($q = $k - $W + 1; $q -le $k; $q++) { if ($q -ge 0) { $x = $at[$q]; if ($x -eq $x) { $s.Add($x) } } }
            if ($s.Count -eq 0) { continue }
            $u = New-Object double[] $s.Count; for ($i = 0; $i -lt $s.Count; $i++) { $u[$i] = $s[$i] }
            [Array]::Sort($u); $med = $u[[int]($u.Count / 2)]
            $lag = (W ($at[$k - $h] - $med))     # Nachlauf gegen die MITTE des Fensters
            $dt = ($t[$k] - $t[$k - $h]) / 1000.0
            if ($dt -le 0) { continue }
            $om = [math]::Abs((W ($crs[$k] - $crs[$k - $h]))) / $dt    # Kursrate aus Positionen
            if ($om -lt 3.0) { $lagG.Add([math]::Abs($lag)) }
            elseif ($om -lt 10.0) { $lagL.Add([math]::Abs($lag)); $msL.Add([math]::Abs($lag) / $om * 1000.0) }
            else { $lagE.Add([math]::Abs($lag)) }
        }
        '   {0,-10} {1,12} {2,10} {3,10} {4,12}' -f ("med$W"), `
            ('p90 {0:N2} Grad' -f (P $lagG 0.9)), ('p90 {0:N2}' -f (P $lagL 0.9)), ('p90 {0:N2}' -f (P $lagE 0.9)), ('p50 {0:N0}' -f (P $msL 0.5))
    }
}
