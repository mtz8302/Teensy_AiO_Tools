param([string]$Match = '2026-10-05', [double]$WB = 2.14, [double]$Fac = 1.0, [double]$RCap = 1.5, [double]$Reseed = 30, [double]$MinV = 2.0, [double]$MaxRate = 1.5)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src')
$DEG = 57.29577951308232; $mm = 111320.0
# --- WATCHDOG (2026-10-05): schleifenfreie Wrapper statt der while-Schleifen aus HrLog.ps1.
# Grund: while ($a -lt 0) { $a += 360 } terminiert bei -Infinity nie (-Inf+360=-Inf) ->
# Endlosschleife, keine Ausgabe, 100% CPU. +/-Infinity entsteht, wenn ein Log-Feld einen
# ueberlaufenden Wert hat, denn .NET Framework double.TryParse liefert dann true + Infinity.
# Ausserdem: alle nicht-endlichen Eingangswerte werden in Arr() auf NaN gezogen (NaN ist in
# diesen Tools die Konvention fuer "unbekannt" und wird ueberall geprueft).
function Wrap360([double]$a) { $a = $a % 360.0; if ($a -lt 0.0) { $a += 360.0 }; return $a }
function Wrap180([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
function Arr($x, [int]$n, [double]$def) {
    $a = New-Object double[] $n
    if ($null -eq $x) { for ($i = 0; $i -lt $n; $i++) { $a[$i] = $def } }
    else {
        for ($i = 0; $i -lt $n; $i++) {
            $w = [double]$x[$i]
            if ([double]::IsNaN($w) -or [double]::IsInfinity($w)) { $a[$i] = [double]::NaN } else { $a[$i] = $w }
        }
    }
    return , $a
}
# =================================================================================
# _livesim.ps1 - SIMULATION des LIVE-Gates + verbessertes psi (Operator 2026-10-05).
# Drei Varianten auf denselben Geradeaus-Frames, gemessen gegen den COG:
#   heute        = psi wie geloggt                (cog-psi)
#   psi besser   = psi-REPLAY mit R-Deckel        (R = max(uni_hdgsd,1.5), Fac, Reseed)
#   LIVE-Gate    = Empfaenger-Azimut wenn das Gate offen ist (sonst psi besser)
# Gate: hasDualHeading && fixQ>=4 && |roll|<=30 && |baseline_dev|<=5 Prozent
#       Hysterese: rein bei uni_hdgsd<=0.8 && uni_ptchsd<=1.5, raus bei >2.0 / >3.0.
# =================================================================================
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 300) { continue }
    $n = $d.n
    $t = Arr $d.t_ms $n 0; $lat = Arr $d.lat $n 0; $lon = Arr $d.lon $n 0
    $v = Arr $d.v_mps $n 0; $w = Arr $d.wheel_deg $n 0; $att = Arr $d.att_hdg_deg $n 0
    $psiL = Arr $d.psi_deg $n 0; $cog = Arr $d.cog_deg $n 0; $rev = Arr $d.rev $n 0
    $az = Arr $d.az_out $n 0; $sd = Arr $d.uni_hdgsd $n 99; $psd = Arr $d.uni_ptchsd $n 99
    $bd = Arr $d.baseline_dev_pct $n 99; $rl = Arr $d.roll_deg $n 0; $fq = Arr $d.fixQ $n 0
    $o = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $n; $k++) { $o.Add($az[$k] - $psiL[$k]) }
    $offCfg = (Pct $o 0.5)
    $crs = New-Object double[] $n; $j2 = 1
    for ($k = 0; $k -lt $n; $k++) {
        if ($j2 -le $k) { $j2 = $k + 1 }
        while (($j2 -lt $n) -and (($t[$j2] - $t[$k]) -lt 1000)) { $j2++ }
        if (($j2 -ge $n) -or ([math]::Abs($lat[$k]) -lt 1.0)) { $crs[$k] = [double]::NaN; continue }
        $cl = [math]::Cos($lat[$k] * [math]::PI / 180)
        $crs[$k] = Wrap360 ([math]::Atan2((($lon[$j2] - $lon[$k]) * $mm * $cl), (($lat[$j2] - $lat[$k]) * $mm)) * 180 / [math]::PI)
    }
    $str = New-Object bool[] $n
    for ($k = 10; $k -lt ($n - 10); $k++) {
        if ($rev[$k] -ne 0) { continue }
        if ($v[$k] -lt $MinV) { continue }
        if ([math]::Abs($w[$k]) -gt 1.5) { continue }
        if (($crs[$k] -ne $crs[$k]) -or ($crs[$k - 10] -ne $crs[$k - 10])) { continue }
        if ([math]::Abs((Wrap180 ($crs[$k] - $crs[$k - 10]))) -gt $MaxRate) { continue }
        $str[$k] = $true
    }
    $L = $WB * $Fac; $psi = 0.0; $p11 = 4.0; $init = $false; $ema = 25.0; $lastInn = 0.0; $gate = $false
    $lToday = New-Object System.Collections.Generic.List[double]
    $lPsi = New-Object System.Collections.Generic.List[double]
    $lGate = New-Object System.Collections.Generic.List[double]
    $nGate = 0; $nStr = 0
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($t[$k] - $t[$k - 1]) / 1000.0
        if ($dt -le 0.001 -or $dt -gt 0.5) { continue }
        $attOk = ($att[$k] -gt 0.001)
        if ($attOk -and ($fq[$k] -ge 4) -and ([math]::Abs($rl[$k]) -le 30.0) -and ([math]::Abs($bd[$k]) -le 5.0)) {
            if (-not $gate) { if (($sd[$k] -le 0.8) -and ($psd[$k] -le 1.5)) { $gate = $true } }
            elseif (($sd[$k] -gt 2.0) -or ($psd[$k] -gt 3.0)) { $gate = $false }
        } elseif (-not $attOk) { $gate = $false }
        $z = [double]::NaN
        if ($attOk) { $z = $att[$k] - $offCfg }
        if (-not $init) { if ($z -eq $z) { $psi = $z; $init = $true }; continue }
        $yr = 0.0
        if ($v[$k] -gt 0.05) {
            $yr = $DEG * $v[$k] * [math]::Tan($w[$k] / $DEG) / $L
            if ([math]::Abs($yr) -gt 60.0) { $yr = 0.0 }
            if (([math]::Abs($lastInn) -ge 10.0) -and (($yr -gt 0.0) -ne ($lastInn -gt 0.0))) { $yr = 0.0 }
        }
        $psi = Wrap360 ($psi + $yr * $dt); $p11 += (4.7 * $dt) * (4.7 * $dt)
        if ($z -eq $z) {
            $innov = Wrap180 ($z - $psi)
            if ([math]::Abs($innov) -gt $Reseed) { $psi = Wrap360 $z; $p11 = 4.0 }
            else {
                $R = [math]::Sqrt([math]::Max(0.0, $ema - $p11)); if (-not ($R -gt 0.0)) { $R = 4.0 }
                if ($RCap -gt 0.0 -and $R -gt $RCap) { $R = $RCap }
                if ($R -lt 1.0) { $R = 1.0 }
                $K = $p11 / ($p11 + $R * $R); $psi = Wrap360 ($psi + $K * $innov); $p11 = (1.0 - $K) * $p11
            }
            $ema += 0.01 * ($innov * $innov - $ema); $lastInn = $innov
        }
        if ($str[$k]) {
            $nStr++
            $lToday.Add((Wrap180 ($cog[$k] - $psiL[$k])))
            $lPsi.Add((Wrap180 ($cog[$k] - $psi)))
            if ($gate) { $nGate++; $lGate.Add((Wrap180 ($cog[$k] - ($att[$k] - $offCfg)))) }
            else { $lGate.Add((Wrap180 ($cog[$k] - $psi))) }
        }
    }
    ''; '================ {0}   (Fac {1:N2} = {2:N2} m, RCap {3:N1}, Reseed {4:N0}, Gate offen {5:N0}%, n={6})' -f `
        $f.Name, $Fac, $L, $RCap, $Reseed, (100.0 * $nGate / [math]::Max(1, $nStr)), $nStr
    '   {0,30}  p50 {1,7:N2}  max|.| {2,7:N2}' -f 'heute (psi geloggt)', (Pct $lToday 0.5), [math]::Max([math]::Abs((($lToday | Measure-Object -Minimum).Minimum)), [math]::Abs((($lToday | Measure-Object -Maximum).Maximum)))
    '   {0,30}  p50 {1,7:N2}  max|.| {2,7:N2}' -f 'psi verbessert (R-Deckel)', (Pct $lPsi 0.5), [math]::Max([math]::Abs((($lPsi | Measure-Object -Minimum).Minimum)), [math]::Abs((($lPsi | Measure-Object -Maximum).Maximum)))
    '   {0,30}  p50 {1,7:N2}  max|.| {2,7:N2}' -f 'LIVE-Gate + psi verbessert', (Pct $lGate 0.5), [math]::Max([math]::Abs((($lGate | Measure-Object -Minimum).Minimum)), [math]::Abs((($lGate | Measure-Object -Maximum).Maximum)))
}
