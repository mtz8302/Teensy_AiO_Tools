param([string]$Match = '2026-10-06', [double]$MinV = 0.5, [int]$Trace = 2)
# =================================================================================
# _aog.ps1 (2026-10-06) - was kommt bei AgOpenGPS an, und woher?
#   Alle Winkel im AOG-System (AOG addiert den Montage-Offset selbst):
#     psi        = Heading-Bridge-Zustand (Modell/Projektion)   -> AOG-System
#     az_out - mount = das, was der Empfaenger liefert          -> AOG-System
#       (mount = Spalte 21, z.B. -87.9  ->  psi = az_out + 87.9)
#   Messungen je Log:
#     sk_psi  = |psi - travel|          (Schraeglauf, wenn der Zustand rausgeht)
#     sk_az   = |az_out - mount - travel|  (Schraeglauf, wenn der Empfaenger rausgeht)
#     d_azpsi = |az_out - mount - psi|  (>3 Grad = Empfaengerwert weicht vom Modell ab)
# =================================================================================
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function W180([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function P([double[]]$a, [double]$p) { if ($null -eq $a -or $a.Count -eq 0) { return [double]::NaN }; $b = [double[]]$a.Clone(); [Array]::Sort($b); return $b[[int][math]::Floor($p * ($b.Count - 1))] }
function Cnt([double[]]$a, [double]$x) { $c = 0; foreach ($z in $a) { if ($z -gt $x) { $c++ } }; return $c }

foreach ($f in @(Get-ChildItem -File -Filter '2026*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -ge 100) { $rows.Add($p) }
    }
    $n = $rows.Count
    if ($n -lt 60) { continue }
    $t = New-Object double[] $n; $v = New-Object double[] $n; $psi = New-Object double[] $n
    $az = New-Object double[] $n; $mn = New-Object double[] $n; $trw = New-Object double[] $n
    $sd = New-Object double[] $n; $qf = New-Object double[] $n; $atq = New-Object double[] $n
    $osn = New-Object double[] $n; $st = New-Object string[] $n; $bdv = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]
        $t[$i] = Num $r[0]; $v[$i] = Num $r[3]; $psi[$i] = Num $r[11]; $az[$i] = Num $r[48]
        $mn[$i] = Num $r[21]; $trw[$i] = Num $r[62]; $sd[$i] = Num $r[89]; $qf[$i] = Num $r[7]
        $atq[$i] = Num $r[91]; $osn[$i] = Num $r[92]; $st[$i] = $r[15]; $bdv[$i] = Num $r[25]
    }
    $sp = New-Object System.Collections.Generic.List[double]
    $sa = New-Object System.Collections.Generic.List[double]
    $dz = New-Object System.Collections.Generic.List[double]
    $saLive = New-Object System.Collections.Generic.List[double]
    $best = New-Object System.Collections.Generic.List[object]
    for ($i = 15; $i -lt $n; $i++) {
        if (($v[$i] -gt $MinV) -and ($trw[$i] -gt 0.5) -and ($trw[$i] -eq $trw[$i]) -and ($psi[$i] -eq $psi[$i]) -and ($az[$i] -eq $az[$i]) -and ($mn[$i] -eq $mn[$i])) {
            $skP = [math]::Abs((W180 ($psi[$i] - $trw[$i])))
            $skA = [math]::Abs((W180 ($az[$i] - $mn[$i] - $trw[$i])))
            $dAP = [math]::Abs((W180 ($az[$i] - $mn[$i] - $psi[$i])))
            $sp.Add($skP); $sa.Add($skA); $dz.Add($dAP)
            if ($dAP -gt 3.0) { $saLive.Add($skA) }
            if ($skA -gt 8.0) { $best.Add([pscustomobject]@{ i = $i; sk = $skA; dAP = $dAP; ts = ($t[$i] - $t[0]) / 1000.0 }) }
        }
    }
    $A = $sp.ToArray(); $B = $sa.ToArray(); $D = $dz.ToArray(); $L = $saLive.ToArray()
    ''; '=' * 104
    ' {0}' -f $f.Name
    '   Epochen mit Fahrtrichtung: {0} von {1}' -f $A.Count, $n
    '   SCHRAEGLAUF  psi  (Modell/Zustand):  p50 {0,5:N1}  p90 {1,5:N1}  p99 {2,5:N1}  max {3,5:N1}   >5 Grad: {4}   >10: {5}' -f (P $A 0.5), (P $A 0.9), (P $A 0.99), (P $A 1.0), (Cnt $A 5), (Cnt $A 10)
    '   SCHRAEGLAUF  Empfaenger (az-mnt):   p50 {0,5:N1}  p90 {1,5:N1}  p99 {2,5:N1}  max {3,5:N1}   >5 Grad: {4}   >10: {5}' -f (P $B 0.5), (P $B 0.9), (P $B 0.99), (P $B 1.0), (Cnt $B 5), (Cnt $B 10)
    '   Empfaengerwert vs Modell (|az-mnt-psi|): p50 {0,5:N1}  p90 {1,5:N1}  max {2,5:N1}' -f (P $D 0.5), (P $D 0.9), (P $D 1.0)
    '        Empfaenger geht raus (Abweichung >3 Grad): ' + $L.Length + ' Epochen'
    if ($L.Length -gt 0) { '   -> nur dort, wo der Empfaenger rausgeht: Schraeglauf p50 {0:N1}  p90 {1:N1}  max {2:N1}' -f (P $L 0.5), (P $L 0.9), (P $L 1.0) }
    if ($best.Count -gt 0) {
        '   schlimmste Frames (Schraeglauf > 8 Grad), Spur +-4 Epochen:' -f
        '     {0,7} {1,5} {2,4} {3,6} {4,7} {5,7} {6,7} {7,7} {8,5} {9,5} {10,7}   {11}' -f 't_s', 'v', 'qf', 'sd', 'att', 'psi', 'az-mnt', 'travel', 'atq', 'outsn', 'skew', 'state'
        foreach ($e in ($best | Sort-Object sk -Descending | Select-Object -First $Trace)) {
            for ($k = [math]::Max(15, $e.i - 4); $k -le [math]::Min($n - 1, $e.i + 4); $k++) {
                $skk = [math]::Abs((W180 ($az[$k] - $mn[$k] - $trw[$k])))
                '     {0,7:N1} {1,5:N1} {2,4:N0} {3,6:N1} {4,7:N1} {5,7:N1} {6,7:N1} {7,7:N1} {8,5:N0} {9,5:N0} {10,7:N1}   {11}' -f (($t[$k] - $t[0]) / 1000.0), $v[$k], $qf[$k], $sd[$k], $att[$k], $psi[$k], ($az[$k] - $mn[$k]), $trw[$k], $atq[$k], $osn[$k], $skk, $st[$k]
            }
            ''
        }
    }
}
