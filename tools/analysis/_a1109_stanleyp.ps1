# _a1109_stanleyp.ps1 - 2026-11-09. STANLEY gegen PP im SELBEN Log.
# Betreiber: "das Baeume bach bruecke autosteer ist am Anfang Stanley, ab der Haelfte
# (guter Empfang) PP". Damit ist der Vergleich zum ersten Mal direkt messbar:
# gleiches Fahrzeug, gleiche Strecke, gleiche Firmware - nur AOGs Lenkmodell anders.
#
# Gemessen je Haelfte:
#   Heading-Rate (az_out, was AOG sieht)   -> identische Firmware, muss gleich sein
#   AOG-Sollrate (aog_tgt_deg)             -> die REAKTION von AOG
#   Verstaerkung = p90(d aog_tgt) / p90(d az_out)   -> "Grad Lenksoll je Grad Heading-Zittern"
#   VWAS-Rate (wheel_deg)                  -> was der Motor tut
#   errTrack                               -> was AOG als Schraeglage zeichnet
param([string]$Filter = '2026-11-09*brücke autosteer*', [double]$SplitAt = 0.5)
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
foreach ($f in @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $n = $rows.Count
    $half = [int]($n * $SplitAt)
    ''
    '=== {0}   ({1} Frames, Teilung bei Frame {2})' -f $f.Name, $n, $half
    foreach ($h in 0, 1) {
        $name = 'Teil 1 (Stanley)'
        if ($h -eq 1) { $name = 'Teil 2 (PP)' }
        $rAz = New-Object System.Collections.Generic.List[double]
        $rTg = New-Object System.Collections.Generic.List[double]
        $rWh = New-Object System.Collections.Generic.List[double]
        $rErr = New-Object System.Collections.Generic.List[double]
        $qf4 = 0; $cnt = 0; $pt = $null
        $a = [Math]::Max(0, $h * $half); $b = [Math]::Min($n, ($h + 1) * $half)
        for ($i = $a; $i -lt $b; $i++) {
            $p = $rows[$i].Groups['r'].Value.Split(',')
            if ($p.Count -lt 120) { continue }
            $t = N $p[0]; $v = N $p[3]; $az = N $p[48]; $tg = N $p[49]; $wh = N $p[10]; $tr = N $p[62]
            $cnt++
            if ((N $p[7]) -eq 4) { $qf4++ }
            if (($v -gt 0.3) -and ($az -eq $az) -and ($tr -eq $tr)) {
                $e = [math]::Abs((W ($az + 88 - $tr))); if ($e -lt 90) { $rErr.Add($e) }
            }
            if ($null -ne $pt) {
                $dt = ($t - $pt.t) / 1000.0
                if ($dt -gt 0.02 -and $dt -lt 0.5 -and $v -gt 0.3 -and $pt.v -gt 0.3) {
                    if ($az -eq $az -and $pt.az -eq $pt.az) { $rAz.Add([math]::Abs((W ($az - $pt.az))) / $dt) }
                    if ($tg -eq $tg -and $pt.tg -eq $pt.tg -and [math]::Abs($tg) -lt 900) { $rTg.Add([math]::Abs($tg - $pt.tg) / $dt) }
                    if ($wh -eq $wh -and $pt.wh -eq $pt.wh) { $rWh.Add([math]::Abs($wh - $pt.wh) / $dt) }
                }
            }
            $pt = [pscustomobject]@{ t = $t; v = $v; az = $az; tg = $tg; wh = $wh }
        }
        $verst = (P $rTg 0.9) / [Math]::Max(0.01, (P $rAz 0.9))
        '  {0,-16} qf4 {1,3:N0}% | Heading p50/90/99 {2,5:N1}/{3,5:N1}/{4,5:N1} | AOG-Soll {5,5:N1}/{6,5:N1}/{7,5:N1} | Verstaerkung {8,4:N2} | VWAS-Rate p90 {9,5:N1} | errTrack p50/90 {10,5:N1}/{11,5:N1}' -f `
            $name, (100.0 * $qf4 / [Math]::Max(1, $cnt)), (P $rAz 0.5), (P $rAz 0.9), (P $rAz 0.99), (P $rTg 0.5), (P $rTg 0.9), (P $rTg 0.99), $verst, (P $rWh 0.9), (P $rErr 0.5), (P $rErr 0.9)
    }
}
