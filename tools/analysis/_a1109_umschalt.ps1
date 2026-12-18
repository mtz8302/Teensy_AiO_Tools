# _a1109_umschalt.ps1 - 2026-11-09. WAS passiert beim Umschalten von out_snap?
#
# B11.19 hat gezeigt: 56 % der Heading-Spitzen sitzen auf einem Wechsel von out_snap
# (Basisrate 7,5 % -> Faktor 7,5). out_snap sagt, welchen Weg die Ausgangsglaettung nahm:
#   0 = Residual ratenbegrenzt (kein Sprung erreicht AOG)
#   1 = durchgeschlagen (saubere Epoche, ohne Verzoegerung)
#   2 = kein Residual
# Dieses Werkzeug legt die 5 Frames VOR und NACH jedem Wechsel nebeneinander und zeigt, ob
# der Residual (out_res) beim Wechsel verloren geht oder mitgenommen wird.
#
# Spalten (0-basiert): 0 t | 3 v | 5 att | 47 roll_bridge | 48 az_out | 91 att_q
#   92 out_snap | 93 out_sm | 94 out_res | 95 out_lim | 97 netclip
param(
    [string]$Filter = '2026-11-09*PP*',
    [int]$Top = 6,
    [int]$Context = 5
)
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }

foreach ($f in @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $n = $rows.Count
    if ($n -lt 300) { continue }
    $t = New-Object double[] $n; $v = New-Object double[] $n; $az = New-Object double[] $n
    $sn = New-Object double[] $n; $sm = New-Object double[] $n; $rs = New-Object double[] $n
    $lm = New-Object double[] $n; $aq = New-Object double[] $n; $at = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $p = $rows[$i].Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { $t[$i] = [double]::NaN; continue }
        $t[$i] = N $p[0]; $v[$i] = N $p[3]; $at[$i] = N $p[5]; $az[$i] = N $p[48]
        $aq[$i] = N $p[91]; $sn[$i] = N $p[92]; $sm[$i] = N $p[93]; $rs[$i] = N $p[94]; $lm[$i] = N $p[95]
    }

    # Wechsel finden + Spitzenrate am Wechsel
    $chg = New-Object System.Collections.Generic.List[object]
    $nSnap = @{}; $rates = New-Object System.Collections.Generic.List[double]
    for ($k = 1; $k -lt $n; $k++) {
        if (($sn[$k] -ne $sn[$k]) -or ($sn[$k - 1] -ne $sn[$k - 1])) { continue }
        $key = '{0}->{1}' -f [int]$sn[$k - 1], [int]$sn[$k]
        if (-not $nSnap.ContainsKey($key)) { $nSnap[$key] = 0 }
        $nSnap[$key]++
        if ($sn[$k] -eq $sn[$k - 1]) { continue }
        $dt = ($t[$k] - $t[$k - 1]) / 1000.0
        if ($dt -lt 0.02 -or $dt -gt 0.5) { continue }
        if (-not ($v[$k] -gt 0.05)) { continue }
        $r = [double]::NaN
        if (($az[$k] -eq $az[$k]) -and ($az[$k - 1] -eq $az[$k - 1])) { $r = [math]::Abs((W ($az[$k] - $az[$k - 1]))) / $dt }
        $chg.Add([pscustomobject]@{ k = $k; r = $r; from = [int]$sn[$k - 1]; to = [int]$sn[$k] })
        if ($r -eq $r) { $rates.Add($r) }
    }

    ''
    '=== {0}   ({1} Frames)' -f $f.Name, $n
    '   out_snap-Wechsel: {0} Frames | Rate an diesen Frames p50 {1:N1} p90 {2:N1} max {3:N0} Grad/s' -f $chg.Count, (P $rates 0.5), (P $rates 0.9), (P $rates 1.0)
    '   Uebergaenge: ' + (($nSnap.GetEnumerator() | Sort-Object { -$_.Value } | Select-Object -First 6 | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  ')

    # Die schlimmsten Wechsel mit Kontext
    foreach ($e in @($chg | Where-Object { $_.r -eq $_.r } | Sort-Object { -$_.r } | Select-Object -First $Top)) {
        '   --- Wechsel {0}->{1} bei t={2:N1} s, Rate {3:N1} Grad/s' -f $e.from, $e.to, ($t[$e.k] / 1000.0), $e.r
        '        t[s]   v   sn  out_sm  out_res  out_lim   az_out   att_q      d(az)' -f ''
        $a = [Math]::Max(1, $e.k - $Context); $b = [Math]::Min($n - 1, $e.k + $Context)
        for ($q = $a; $q -le $b; $q++) {
            $d = if (($az[$q] -eq $az[$q]) -and ($az[$q - 1] -eq $az[$q - 1])) { (W ($az[$q] - $az[$q - 1])) } else { [double]::NaN }
            $mark = if ($q -eq $e.k) { ' <<<' } else { '' }
            '      {0,7:N1} {1,4:N1} {2,3:N0} {3,7:N1} {4,8:N2} {5,7:N2} {6,8:N1} {7,6:N0} {8,8:N2}{9}' -f `
                ($t[$q] / 1000.0), $v[$q], $sn[$q], $sm[$q], $rs[$q], $lm[$q], $az[$q], $aq[$q], $d, $mark
        }
    }
}
