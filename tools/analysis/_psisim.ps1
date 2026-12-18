param([string]$Match = '2026-10-04', [double]$WB = 2.14, [double]$Fac = 1.3, [double]$RCap = 1.5, [double]$Reseed = 30, [double]$MaxRate = 1.5, [double]$MinV = 2.0)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src')
$DEG = 57.29577951308232
$mm = 111320.0
function Col($arr, [int]$i) { if ($null -eq $arr) { return [double]::NaN }; return [double]$arr[$i] }
# =================================================================================
# _psisim.ps1 - psi OFFLINE NACHRechnen mit verstellbaren Grenzen (Operator 2026-10-05).
#   -Fac     Faktor auf die effektive Wheelbase: L_eff = WB*Fac (1.3 = Modell dreht
#            1/1.3 so viel; Faktor > 1 verkleinert die Modelldrehung)
#   -RCap    Deckel fuer R der Attitude in Grad (0 = heute: adaptiv, 1...12 Grad)
#   -Reseed  Re-Seed-Schwelle in Grad (heute 120)
# Praediktion/Auswertung wie in HeadingBridge (ModelOpposedAtt-Mute, K1 = p11/(p11+R^2),
# q = 4,7 Grad/s), Messung = att - Offset der Firmware. Validiert wird auf den
# Geradeaus-Frames (1-s-Positionskurs, v >= MinV, |wheel| <= 1,5 Grad) gegen den COG.
# =================================================================================
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 400) { continue }
    $n = $d.n
    $o1 = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $n; $k++) {
        $az = Col $d.az_out $k; $ps = Col $d.psi_deg $k
        if (($az -eq $az) -and ($ps -eq $ps)) { $o1.Add($az - $ps) }
    }
    $offCfg = (Pct $o1 0.5)                       # az_out - psi  (=-88,2)
    $crs = New-Object double[] $n
    $j2 = 1
    for ($k = 0; $k -lt $n; $k++) {
        if ($j2 -le $k) { $j2 = $k + 1 }
        while (($j2 -lt $n) -and (($d.t_ms[$j2] - $d.t_ms[$k]) -lt 1000)) { $j2++ }
        if ($j2 -ge $n) { $crs[$k] = [double]::NaN; continue }
        $latk = Col $d.lat $k
        if ([math]::Abs($latk) -lt 1.0) { $crs[$k] = [double]::NaN; continue }
        $clk = [math]::Cos($latk * [math]::PI / 180)
        $dn = ((Col $d.lat $j2) - $latk) * $mm
        $de = ((Col $d.lon $j2) - (Col $d.lon $k)) * $mm * $clk
        $crs[$k] = Wrap360 ([math]::Atan2($de, $dn) * 180 / [math]::PI)
    }
    $str = New-Object bool[] $n
    for ($k = 10; $k -lt ($n - 10); $k++) {
        if ($d.rev[$k] -ne 0) { continue }
        if ((Col $d.v_mps $k) -lt $MinV) { continue }
        if ([math]::Abs((Col $d.wheel_deg $k)) -gt 1.5) { continue }
        if (($crs[$k] -ne $crs[$k]) -or ($crs[$k - 10] -ne $crs[$k - 10])) { continue }
        if ([math]::Abs((Wrap180 ($crs[$k] - $crs[$k - 10]))) -gt $MaxRate) { continue }
        $str[$k] = $true
    }
    $L = $WB * $Fac
    $psi = 0.0; $p11 = 4.0; $init = $false; $ema = 25.0; $lastInnov = 0.0
    $lRef = New-Object System.Collections.Generic.List[double]
    $lSim = New-Object System.Collections.Generic.List[double]
    $rSum = 0.0; $rN = 0
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t_ms[$k] - $d.t_ms[$k - 1]) / 1000.0
        if ($dt -le 0.001 -or $dt -gt 0.5) { continue }
        $att = Col $d.att_hdg_deg $k
        $v = Col $d.v_mps $k; $w = Col $d.wheel_deg $k
        $z = [double]::NaN
        if (($att -gt 0.001) -and ($w -eq $w) -and ($v -eq $v)) { $z = $att - $offCfg }
        if (-not $init) { if ($z -eq $z) { $psi = $z; $init = $true }; continue }
        $yr = 0.0
        if (($w -eq $w) -and ($v -gt 0.05)) {
            $yr = $DEG * $v * [math]::Tan($w / $DEG) / $L
            if ([math]::Abs($yr) -gt 60.0) { $yr = 0.0 }
            if (([math]::Abs($lastInnov) -ge 10.0) -and (($yr -gt 0.0) -ne ($lastInnov -gt 0.0))) { $yr = 0.0 }
        }
        $psi = Wrap360 ($psi + $yr * $dt)
        $p11 += (4.7 * $dt) * (4.7 * $dt)
        if ($z -eq $z) {
            $innov = Wrap180 ($z - $psi)
            if ([math]::Abs($innov) -gt $Reseed) { $psi = Wrap360 $z; $p11 = 4.0 }
            else {
                $R = [math]::Sqrt([math]::Max(0.0, $ema - $p11)); if (-not ($R -gt 0.0)) { $R = 4.0 }
                if ($RCap -gt 0.0 -and $R -gt $RCap) { $R = $RCap }
                if ($R -lt 1.0) { $R = 1.0 }
                $K = $p11 / ($p11 + $R * $R)
                $psi = Wrap360 ($psi + $K * $innov)
                $p11 = (1.0 - $K) * $p11
                $rSum += $R; $rN++
            }
            $ema += 0.01 * ($innov * $innov - $ema)
            $lastInnov = $innov
        }
        if ($str[$k]) {
            $lRef.Add((Wrap180 ((Col $d.cog_deg $k) - (Col $d.psi_deg $k))))
            $lSim.Add((Wrap180 ((Col $d.cog_deg $k) - $psi)))
        }
    }
    ''; '================ {0}   (Fac {1:N2} -> L_eff {2:N2} m, RCap {3:N1} Grad, Reseed {4:N0} Grad)' -f $f.Name, $Fac, $L, $RCap, $Reseed
    '   Geradeaus-Frames {0,4}   mittleres R {1,6:N2} Grad   cog-psi IST p50 {2,7:N2} min {3,7:N2} max {4,7:N2}' -f `
        $lSim.Count, ($rSum / [math]::Max(1, $rN)), (Pct $lRef 0.5), (($lRef | Measure-Object -Minimum).Minimum), (($lRef | Measure-Object -Maximum).Maximum)
    '   cog-psi SIM p50 {0,7:N2} min {1,7:N2} max {2,7:N2}' -f (Pct $lSim 0.5), (($lSim | Measure-Object -Minimum).Minimum), (($lSim | Measure-Object -Maximum).Maximum)
}
