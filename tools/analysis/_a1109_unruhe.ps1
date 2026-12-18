# _a1109_unruhe.ps1 - 2026-11-09. WO kommt die unruhige Lenkung her?
#
# Betreiber: "die Lenkung war in schlechten Bereichen sehr unruhig", Strecke asphaltiert und
# stetig, "oft lief nur das roll davon, was die Position bei 2 m Antennenhoehe stark aendert".
# Knicklenker-Logs = kein LWS, kein Motor (reine Aufzeichnung), Fendt-Logs = Autosteer.
#
# Alle Raten pro SEKUNDE (dt aus t_ms, nicht angenommen):
#   Heading |d az_out|/dt (das bekommt AOG), |d att|/dt (roher Zeuge), errTrack
#   Roll    |d roll_bridge|/dt, Spruenge je Frame, AOG-Querversatz sin(roll)*Hoehe
#   Position|pub_step|, Lenkung |d wheel|/dt und |d aog_tgt|/dt
#   Zusammenhang: Sitzt das Lenk-Zappeln auf Heading-Spruengen oder auf Roll-Spruengen?
#
# Spalten (0-basiert, am 11-09 gegen den HR_HDR des Logs geprueft):
#   0 t_ms  3 v_mps  5 att_hdg  6 roll  7 qf 10 wheel 14 src 15 state
#   47 roll_bridge 48 az_out 49 aog_tgt 50 pwm 62 travel 66 pub_step
#   75 roll_src 89 uni_hdgsd 91 att_q 120 veh_type
param(
    [string]$Filter = '2026-11-09*.txt',
    [double]$AntHoeheM = 2.0
)
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$p) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($p * ($a.Count - 1))] }
function Mx($l) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -eq 0) { return [double]::NaN }; return ($a | Measure-Object -Maximum).Maximum }
function Md($l) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -eq 0) { return [double]::NaN }; return ($a | Measure-Object -Average).Average }
function TopH($h, $tot) { (($h.GetEnumerator() | Sort-Object { -$_.Value } | Select-Object -First 4 | ForEach-Object { "{0}={1:N0}%" -f $_.Key, (100.0 * $_.Value / [Math]::Max(1, $tot)) }) -join ' ') }

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$logs = @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)
if ($logs.Count -eq 0) { throw "kein Log fuer '$Filter' in $root" }

foreach ($f in $logs) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $rows = [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')

    $rateAz = New-Object System.Collections.Generic.List[double]
    $rateAtt = New-Object System.Collections.Generic.List[double]
    $rateRb = New-Object System.Collections.Generic.List[double]
    $rateWh = New-Object System.Collections.Generic.List[double]
    $rateTg = New-Object System.Collections.Generic.List[double]
    $jumpRb = New-Object System.Collections.Generic.List[double]
    $errT = New-Object System.Collections.Generic.List[double]
    $stp = New-Object System.Collections.Generic.List[double]
    $dRoll = New-Object System.Collections.Generic.List[double]
    $fr = New-Object System.Collections.Generic.List[object]

    $n = 0; $nMotor = 0
    $veh = @{}; $qfs = @{}; $aqs = @{}; $rsrc = @{}
    $prev = $null

    foreach ($m in $rows) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { continue }
        $t = N $p[0]; $v = N $p[3]
        if ($t -ne $t) { continue }
        $n++
        foreach ($kv in @(@($veh, 124), @($qfs, 7), @($aqs, 91), @($rsrc, 75))) {
            $k = '' + $p[$kv[1]]; if (-not $kv[0].ContainsKey($k)) { $kv[0][$k] = 0 }; $kv[0][$k]++
        }
        $az = N $p[48]; $at = N $p[5]; $rb = N $p[47]; $wh = N $p[10]; $tg = N $p[49]
        $tr = N $p[62]; $ps = N $p[64]

        if ($null -ne $prev) {
            $dt = ($t - $prev.t) / 1000.0
            if ($dt -gt 0.02 -and $dt -lt 0.5 -and $v -gt 0.05 -and $prev.v -gt 0.05) {
                if ($az -eq $az -and $prev.az -eq $prev.az) { $rateAz.Add([math]::Abs((W ($az - $prev.az))) / $dt) }
                if ($at -eq $at -and $prev.at -eq $prev.at) { $rateAtt.Add([math]::Abs((W ($at - $prev.at))) / $dt) }
                if ($rb -eq $rb -and $prev.rb -eq $prev.rb) {
                    $d = [math]::Abs($rb - $prev.rb)
                    $rateRb.Add($d / $dt); $dRoll.Add($d)
                    if ($d -gt 0.5) {
                        $jumpRb.Add([math]::Abs([math]::Sin($rb * [math]::PI / 180) - [math]::Sin($prev.rb * [math]::PI / 180)) * $AntHoeheM)
                    }
                }
                if ($v -gt 0.3) {
                    if ($wh -eq $wh -and $prev.wh -eq $prev.wh) { $rateWh.Add([math]::Abs($wh - $prev.wh) / $dt); $nMotor++ }
                    if ($tg -eq $tg -and $prev.tg -eq $prev.tg -and [math]::Abs($tg) -lt 900) { $rateTg.Add([math]::Abs($tg - $prev.tg) / $dt) }
                }
            }
        }
        if ($v -gt 0.05 -and $az -eq $az -and $tr -eq $tr) {
            $e = [math]::Abs((W ($az + 88 - $tr))); if ($e -lt 90) { $errT.Add($e) }
        }
        if ($ps -eq $ps) { $stp.Add([math]::Abs($ps)) }
        $fr.Add([pscustomobject]@{ t = $t; v = $v; az = $az; at = $at; rb = $rb; wh = $wh; tg = $tg })
        $prev = [pscustomobject]@{ t = $t; v = $v; az = $az; at = $at; rb = $rb; wh = $wh; tg = $tg }
    }

    ''
    '=== {0}' -f $f.Name
    '  Frames {0} | veh_type {1} | qf {2} | att_q {3} | roll_src {4}' -f $n, (TopH $veh $n), (TopH $qfs $n), (TopH $aqs $n), (TopH $rsrc $n)
    '  HEADING  |d az_out|/dt   p50 {0,6:N2} p90 {1,6:N2} p99 {2,6:N2} max {3,7:N1} Grad/s  (Ziel p99 <= 1)' -f (Pk $rateAz 0.5), (Pk $rateAz 0.9), (Pk $rateAz 0.99), (Mx $rateAz)
    '           |d att|/dt      p50 {0,6:N2} p90 {1,6:N2} p99 {2,6:N2} max {3,7:N1} Grad/s  (roher Zeuge)' -f (Pk $rateAtt 0.5), (Pk $rateAtt 0.9), (Pk $rateAtt 0.99), (Mx $rateAtt)
    '           errTrack        p50 {0,6:N2} p90 {1,6:N2} p95 {2,6:N2} p99 {3,7:N1} Grad      (Ziel p90 < 2)' -f (Pk $errT 0.5), (Pk $errT 0.9), (Pk $errT 0.95), (Pk $errT 0.99)
    '  ROLL     |d roll_bridge|/dt p50 {0,5:N2} p90 {1,5:N2} p99 {2,5:N2} max {3,7:N1} Grad/s' -f (Pk $rateRb 0.5), (Pk $rateRb 0.9), (Pk $rateRb 0.99), (Mx $rateRb)
    '           |d roll|/Frame   p50 {0,5:N2} p90 {1,5:N2} p99 {2,5:N2} max {3,7:N1} Grad | Frames mit > 0,5 Grad: {4} (Ziel: keiner > 1)' -f (Pk $dRoll 0.5), (Pk $dRoll 0.9), (Pk $dRoll 0.99), (Mx $dRoll), $jumpRb.Count
    '           AOG-Querversatz daraus (H={0} m) p50 {1,5:N3} p90 {2,5:N3} p99 {3,5:N3} max {4,7:N3} m' -f $AntHoeheM, (Pk $jumpRb 0.5), (Pk $jumpRb 0.9), (Pk $jumpRb 0.99), (Mx $jumpRb)
    '  POSITION |pub_step|       p50 {0,6:N3} p90 {1,6:N3} p99 {2,6:N3} max {3,7:N1} m       (Ziel: kein Schritt > 0,15)' -f (Pk $stp 0.5), (Pk $stp 0.9), (Pk $stp 0.99), (Mx $stp)
    '  LENKUNG  |d wheel|/dt     p50 {0,6:N1} p90 {1,6:N1} p99 {2,6:N1} max {3,7:N0} Grad/s (n {4})' -f (Pk $rateWh 0.5), (Pk $rateWh 0.9), (Pk $rateWh 0.99), (Mx $rateWh), $nMotor
    '           |d aog_tgt|/dt    p50 {0,6:N1} p90 {1,6:N1} p99 {2,6:N1} max {3,7:N0} Grad/s' -f (Pk $rateTg 0.5), (Pk $rateTg 0.9), (Pk $rateTg 0.99), (Mx $rateTg)

    # --- Zusammenhang: sitzt das Lenk-Zappeln auf Heading- oder auf Roll-Spruengen?
    $zeT = 0; $azJ = 0; $rbJ = 0; $beide = 0; $zeAz = 0; $zeRb = 0
    $p2 = $null
    foreach ($r in $fr) {
        if ($null -ne $p2) {
            $dt = ($r.t - $p2.t) / 1000.0
            if ($dt -gt 0.02 -and $dt -lt 0.5 -and $r.v -gt 0.3 -and $p2.v -gt 0.3) {
                $azS = ($r.az -eq $r.az -and $p2.az -eq $p2.az) -and ([math]::Abs((W ($r.az - $p2.az))) / $dt -gt 2)
                $rbS = ($r.rb -eq $r.rb -and $p2.rb -eq $p2.rb) -and ([math]::Abs($r.rb - $p2.rb) -gt 0.5)
                $whS = ($r.wh -eq $r.wh -and $p2.wh -eq $p2.wh) -and ([math]::Abs($r.wh - $p2.wh) / $dt -gt 30)
                if ($whS) { $zeT++; if ($azS) { $azJ++ }; if ($rbS) { $rbJ++ }; if ($azS -and $rbS) { $beide++ } }
                if ($azS) { $zeAz++ }
                if ($rbS) { $zeRb++ }
            }
        }
        $p2 = $r
    }
    '  URSACHE  Lenk-Zappel-Frames {0} | davon Heading-Sprung {1} ({2:N0} %) | Roll-Sprung {3} ({4:N0} %) | beides {5}' -f `
        $zeT, $azJ, (100.0 * $azJ / [Math]::Max(1, $zeT)), $rbJ, (100.0 * $rbJ / [Math]::Max(1, $zeT)), $beide
    '           Frames mit Heading-Sprung (>2 Grad/s) {0} | mit Roll-Sprung (>0,5 Grad) {1}' -f $zeAz, $zeRb
}
