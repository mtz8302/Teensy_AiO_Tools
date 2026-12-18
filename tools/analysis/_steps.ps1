param([string]$Match = '2026-10-06', [double]$Big = 0.4, [int]$Top = 3)
# _steps.ps1 (2026-10-06) - Positionsspruenge aus den neuen Logs.
#   Spalte 63 raw_step  = Schritt des EMPFAENGERS (m je Fix)
#   Spalte 64 pub_step  = Schritt der VEROEFFENTLICHTEN Position (m je Fix)
#   Spalte 65 publim    = 1 -> es wurde die Projektion veroeffentlicht
#   Spalte 15 state, 3 v
# Spaltenkarte aus HeadingBridge.cpp:264-372.
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s.Trim(), $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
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
    $raw = New-Object System.Collections.Generic.List[double]
    $pub = New-Object System.Collections.Generic.List[double]
    $worst = New-Object System.Collections.Generic.List[object]
    $nProj = 0; $t0 = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        $r = $rows[$i]
        if ($i -eq 0) { $t0 = Num $r[0] }
        $a = Num $r[63]; $b = Num $r[64]; $pl = Num $r[65]
        if ($pl -eq 1.0) { $nProj++ }
        if ($a -eq $a) { $raw.Add([math]::Abs($a)); if ([math]::Abs($a) -gt $Big) { $worst.Add([pscustomobject]@{ i = $i; t = ((Num $r[0]) - $t0) / 1000.0; step = [math]::Abs($a); v = Num $r[3]; st = $r[15]; pl = $pl }) } }
        if ($b -eq $b) { $pub.Add([math]::Abs($b)) }
    }
    $A = $raw.ToArray(); $B = $pub.ToArray()
    ''; '=' * 92
    ' {0}' -f $f.Name
    '   Empfaenger-Schritt je Fix (m): p50 {0:N3}  p90 {1:N3}  p99 {2:N3}  max {3:N2}   >{4:N2} m: {5} von {6}' -f (P $A 0.5), (P $A 0.9), (P $A 0.99), (P $A 1.0), $Big, (Cnt $A $Big), $A.Length
    '   VEROEFFENTLICHT   (m): p50 {0:N3}  p90 {1:N3}  p99 {2:N3}  max {3:N2}   >{4:N2} m: {5}   (Projektion veroeffentlicht: {6} Epochen)' -f (P $B 0.5), (P $B 0.9), (P $B 0.99), (P $B 1.0), $Big, (Cnt $B $Big), $nProj
    if ($worst.Count -gt 0) {
        '   {0,7} {1,7} {2,7} {3,6} {4,8} {5,6}' -f 'i', 't_s', 'step_m', 'v', 'state', 'publim'
        foreach ($e in ($worst | Sort-Object step -Descending | Select-Object -First $Top)) {
            '   {0,7} {1,7:N1} {2,7:N2} {3,6:N1} {4,8} {5,6:N0}' -f $e.i, $e.t, $e.step, $e.v, $e.st, $e.pl
        }
    }
}
