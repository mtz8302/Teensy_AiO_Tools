# _jumproll.ps1 - Woher kommen die Positionssprünge? Roll-Aenderung vs. Projektionswechsel
# vs. roll_src-Wechsel. Grund: die Roll-Korrektur verschiebt die Bodenposition um
# h_antenne * sin(roll). Ein Roll-Sprung von 40 Grad ist bei h=2 m ~1,3 m Verschiebung.
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function Pk($l, [double]$q) { $a = $l.ToArray(); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($q * ($a.Count - 1))] }

foreach ($f in @(Get-ChildItem -File -Filter '2026-10-09*.txt' | Sort-Object Name)) {
    $byRoll = New-Object System.Collections.Generic.List[double]
    $noRoll = New-Object System.Collections.Generic.List[double]
    $byLim = New-Object System.Collections.Generic.List[double]
    $bySrc = New-Object System.Collections.Generic.List[double]
    $rsHold = New-Object System.Collections.Generic.List[double]
    $prev = $null
    $nH = 0
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $la = N $p[98]; $lo = N $p[99]; $t = N $p[0]; $ro = N $p[47]; $rs = '' + $p[75]; $pl = N $p[65]
        if (($rs -eq '4') -and ($ro -eq $ro)) { $rsHold.Add([math]::Abs($ro)); $nH++ }
        if (($la -eq $la) -and ($lo -eq $lo) -and ($la -ne 0)) {
            if ($null -ne $prev) {
                $dt = ($t - $prev.t) / 1000.0
                if (($dt -gt 0.02) -and ($dt -lt 1.0)) {
                    $dy = ($la - $prev.la) * 111320.0
                    $dx = ($lo - $prev.lo) * 111320.0 * [math]::Cos($la * [math]::PI / 180.0)
                    $d = [math]::Sqrt($dx * $dx + $dy * $dy)
                    $dro = [math]::Abs($ro - $prev.ro)
                    if ($dro -gt 5) { $byRoll.Add($d) } else { $noRoll.Add($d) }
                    if ($pl -ne $prev.pl) { $byLim.Add($d) }
                    elseif (($rs -ne $prev.rs) -and (($rs -eq '4') -or ($prev.rs -eq '4'))) { $bySrc.Add($d) }
                }
            }
            $prev = [pscustomobject]@{ la = $la; lo = $lo; t = $t; ro = $ro; rs = $rs; pl = $pl }
        }
    }
    '  {0,-48}' -f $f.Name
    '     Roll-Aenderung >5 Grad : n={0,5}  p50 {1,5:N2} p90 {2,5:N2} max {3,6:N2} m' -f $byRoll.Count, (Pk $byRoll 0.5), (Pk $byRoll 0.9), (Pk $byRoll 1.0)
    '     Roll ruhig           : n={0,5}  p50 {1,5:N2} p90 {2,5:N2} max {3,6:N2} m' -f $noRoll.Count, (Pk $noRoll 0.5), (Pk $noRoll 0.9), (Pk $noRoll 1.0)
    '     publim-Wechsel       : n={0,5}  p50 {1,5:N2} p90 {2,5:N2} max {3,6:N2} m' -f $byLim.Count, (Pk $byLim 0.5), (Pk $byLim 0.9), (Pk $byLim 1.0)
    '     roll_src-Wechsel     : n={0,5}  p50 {1,5:N2} p90 {2,5:N2} max {3,6:N2} m' -f $bySrc.Count, (Pk $bySrc 0.5), (Pk $bySrc 0.9), (Pk $bySrc 1.0)
    '     roll_src=4 (Halt)    : n={0,5}  |roll| p50 {1,5:N2} p90 {2,5:N2} max {3,6:N2} Grad' -f $nH, (Pk $rsHold 0.5), (Pk $rsHold 0.9), (Pk $rsHold 1.0)
}
