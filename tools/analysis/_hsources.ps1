param([string]$Match = '2026-10-04 21-0|2026-10-04 20-5', [double]$FixM = 1.0, [double]$BinS = 10, [double]$MinV = 0.6, [int]$Step = 5, [double]$From = -1, [double]$To = -1)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src')   # imu_flags NUMERISCH (Bit4 = IMU-Gierrate treibt das Modell)
$mm = 111320.0
function Col($arr, [int]$i) {
    if ($null -eq $arr) { return [double]::NaN }
    return [double]$arr[$i]
}
# =============================================================================
# _hsources.ps1 - ALLE Heading-Quellen auf EINER Basis: dem 1-m-fix-to-fix-Kurs
# aus lat/lon des Logs. Der ist unabhaengig von Attitude, IMU, Lenkwinkel und Modell.
# (Operator-Idee 2026-10-05: "rechne das Heading aus 1 m fix to fix aus dem Log und
#  vergleiche es mit den anderen Quellen: Modell, IMU, HPR".)
#
#   Spalte "quelle - f2f" [Grad], p50 je 10-s-Bin:
#     psi      = Fusion (das, was AOG bekommt)   -> der sichtbare Fehler
#     att/HPR  = dualHeading (UM982)             -> erwartet ~ -88,2 (Montageversatz)
#     cog      = Empfaenger-COG                  -> erwartet ~0
#     az_out   = das gesendete = psi - Offset    -> wie psi
#     uni_hdg  = UNIHEADINGA                     -> wie att
#   Raten je Bin: |dpsi|, |datt|, |df2f|, |yr|, |dIMUraw| (Grad/s) und die Anzahl
#   "Slam"-Frames: |dpsi| > 0,5 Grad in EINEM 0,1-s-Schritt. Ein Slam kann nur vom
#   Modell kommen, weil nur die Praediktion psi springen laesst.
# =============================================================================
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { Write-Host ('[skip] ' + $f.Name); continue }
    if ($null -eq $d -or $d.n -lt 200) { continue }
    $n = $d.n; $t0 = $d.t_ms[0]

    # --- 1 m fix-to-fix Kurs (zwei Zeiger, monoton) --------------------------------
    $dist = New-Object double[] $n
    for ($k = 1; $k -lt $n; $k++) {
        $latk = Col $d.lat $k
        $clk = if ([math]::Abs($latk) -gt 1.0) { [math]::Cos($latk * [math]::PI / 180) } else { 0.0 }   # pro Frame!
        $dn = ((Col $d.lat $k) - (Col $d.lat ($k - 1))) * $mm
        $de = ((Col $d.lon $k) - (Col $d.lon ($k - 1))) * $mm * $clk
        if ([double]::IsNaN($dn) -or [double]::IsNaN($de) -or $clk -le 0.0) { $dist[$k] = $dist[$k - 1] }
        else { $dist[$k] = $dist[$k - 1] + [math]::Sqrt($dn * $dn + $de * $de) }
    }
    $f2f = New-Object double[] $n
    $j = 1
    for ($k = 0; $k -lt $n; $k++) {
        if ($j -le $k) { $j = $k + 1 }
        while (($j -lt $n) -and (($dist[$j] - $dist[$k]) -lt $FixM)) { $j++ }
        $latk = Col $d.lat $k
        if (($j -ge $n) -or ([math]::Abs($latk) -lt 1.0)) { $f2f[$k] = [double]::NaN; continue }
        $clk = [math]::Cos($latk * [math]::PI / 180)     # pro Frame (lat[0] ist 0 vor dem Fix!)
        $dn = ((Col $d.lat $j) - $latk) * $mm
        $de = ((Col $d.lon $j) - (Col $d.lon $k)) * $mm * $clk
        $f2f[$k] = Wrap360 ([math]::Atan2($de, $dn) * 180 / [math]::PI)
    }

    ''; '================ {0}   ({1} Frames, {2:N1}-m-fix-to-fix-Kurs als Wahrheit)' -f $f.Name, $n, $FixM

    $nb = [int][math]::Floor((($d.t_ms[$n - 1] - $t0) / 1000.0) / $BinS) + 1
    $bN = @(0) * $nb; $bLive = @(0) * $nb; $bSlam = @(0) * $nb
    $cols = @('psi_deg', 'att_hdg_deg', 'cog_deg', 'az_out', 'uni_hdg')
    $bD = @{}
    foreach ($c in $cols) { $bD[$c] = @(); for ($q = 0; $q -lt $nb; $q++) { $bD[$c] += , (New-Object System.Collections.Generic.List[double]) } }
    $bRate = @{}
    foreach ($c in @('psi', 'att', 'f2f', 'yr', 'imu')) { $bRate[$c] = @(); for ($q = 0; $q -lt $nb; $q++) { $bRate[$c] += , (New-Object System.Collections.Generic.List[double]) } }
    $slams = New-Object System.Collections.Generic.List[object]
    $nImu = 0; $imL = New-Object System.Collections.Generic.List[double]; $yrL = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $n; $k++) {
        $bi = [int][math]::Floor((($d.t_ms[$k] - $t0) / 1000.0) / $BinS)
        if ($bi -ge $nb) { $bi = $nb - 1 }; if ($bi -lt 0) { $bi = 0 }
        $bN[$bi] = $bN[$bi] + 1
        if ([string]$d.str.state[$k] -eq 'LIVE') { $bLive[$bi] = $bLive[$bi] + 1 }
        # --- IMU-Gierrate, die ins MODELL geht (imu_flags Bit 2 = Wert 4) -----------
        $imf = Col $d.imu_flags $k
        if (($imf -eq $imf) -and ((($imf -as [int]) -band 4) -ne 0)) {
            $nImu++
            $ir = Col $d.imurate $k; if ($ir -eq $ir) { $imL.Add([math]::Abs($ir)) }
            $yy = Col $d.yr $k; if ($yy -eq $yy) { $yrL.Add([math]::Abs($yy)) }
        }
        if ([double]::IsNaN($f2f[$k])) { continue }
        if ($d.rev[$k] -ne 0) { continue }
        if ($d.v_mps[$k] -lt $MinV) { continue }
        foreach ($c in $cols) {
            $vv = $d.($c)[$k]
            if (-not [double]::IsNaN($vv)) { $bD[$c][$bi].Add((Wrap180 ($vv - $f2f[$k]))) }
        }
        if ($k -lt 1) { continue }
        $dtf = ($d.t_ms[$k] - $d.t_ms[$k - 1]) / 1000.0
        if ($dtf -le 0.001 -or $dtf -gt 1.0) { continue }
        $rate = 1.0 / $dtf
        $dpsi = Wrap180 ($d.psi_deg[$k] - $d.psi_deg[$k - 1])
        $bRate['psi'][$bi].Add([math]::Abs($dpsi) * $rate)
        $bRate['att'][$bi].Add([math]::Abs((Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k - 1]))) * $rate)
        if (-not [double]::IsNaN($f2f[$k - 1])) { $bRate['f2f'][$bi].Add([math]::Abs((Wrap180 ($f2f[$k] - $f2f[$k - 1]))) * $rate) }
        $bRate['yr'][$bi].Add([math]::Abs($d.yr[$k]))
        $bRate['imu'][$bi].Add([math]::Abs((Wrap180 ($d.imu_hdg_raw[$k] - $d.imu_hdg_raw[$k - 1]))) * $rate)
        if ([math]::Abs($dpsi) -gt 0.5) {
            $bSlam[$bi] = $bSlam[$bi] + 1
            $slams.Add([pscustomobject]@{
                t    = [math]::Round(($d.t_ms[$k] - $t0) / 1000.0, 1); d = [math]::Round($dpsi, 2)
                prev = [math]::Round((Wrap180 ($d.psi_deg[$k - 1] - $f2f[$k - 1])), 1)
                aft  = [math]::Round((Wrap180 ($d.psi_deg[$k] - $f2f[$k])), 1)
                yr   = [math]::Round($d.yr[$k], 1); w = [math]::Round($d.wheel_deg[$k], 1)
                v    = [math]::Round($d.v_mps[$k], 1)
                k    = ('{0}/{1}' -f [string]$d.str.state[$k], [string]$d.str.src[$k])
            })
        }
    }
    ''; '   Bin   n  LIVE%   psi-f2f  att-f2f  cog-f2f  az-f2f  uni-f2f |  |dpsi| |datt|  |df2f|  |yr| |imuR|  slam'
    for ($q = 0; $q -lt $nb; $q++) {
        if ($bN[$q] -lt 1) { continue }
        '   {0,4} {1,4} {2,4:N0}% {3,8:N1} {4,8:N1} {5,8:N1} {6,7:N1} {7,8:N1} | {8,6:N1} {9,6:N1} {10,6:N1} {11,5:N0} {12,5:N0}  {13,4}' -f `
            ($q * $BinS), $bN[$q], (100.0 * $bLive[$q] / $bN[$q]), `
            (Pct $bD['psi_deg'][$q] 0.5), (Pct $bD['att_hdg_deg'][$q] 0.5), (Pct $bD['cog_deg'][$q] 0.5), `
            (Pct $bD['az_out'][$q] 0.5), (Pct $bD['uni_hdg'][$q] 0.5), `
            (Pct $bRate['psi'][$q] 0.5), (Pct $bRate['att'][$q] 0.5), (Pct $bRate['f2f'][$q] 0.5), `
            (Pct $bRate['yr'][$q] 0.5), (Pct $bRate['imu'][$q] 0.5), $bSlam[$q]
    }
    ''; '   Slams (|dpsi| > 0,5 Grad in EINEM Frame = >5 Grad/s) - ein Sprung kann nur vom Modell kommen:'
    '      {0,7} {1,7} {2,8} {3,8} {4,8} {5,7} {6,7}  {7}' -f 't_s', 'dpsi', 'psi-f2f vor', 'nach', 'yr', 'wheel', 'v', 'state/src'
    foreach ($s in @($slams | Sort-Object { -[math]::Abs($_.d) } | Select-Object -First 15)) {
        '      {0,7:N1} {1,7:N2} {2,8:N1} {3,8:N1} {4,8:N1} {5,7:N1} {6,7:N1}  {7}' -f $s.t, $s.d, $s.prev, $s.aft, $s.yr, $s.w, $s.v, $s.k
    }
    ''; '   dieselben Slams CHRONOLOGISCH (die fruehen!) - erste 25:'
    '      {0,7} {1,7} {2,8} {3,8} {4,8} {5,7} {6,7}  {7}' -f 't_s', 'dpsi', 'psi-f2f vor', 'nach', 'yr', 'wheel', 'v', 'state/src'
    foreach ($s in @($slams | Sort-Object t | Select-Object -First 25)) {
        '      {0,7:N1} {1,7:N2} {2,8:N1} {3,8:N1} {4,8:N1} {5,7:N1} {6,7:N1}  {7}' -f $s.t, $s.d, $s.prev, $s.aft, $s.yr, $s.w, $s.v, $s.k
    }
    ''; '   --- Zeitachse (jeder {0}. Frame)' -f $Step
    '      {0,7} {1,6} {2,7} {3,8} {4,8} {5,8} {6,8} {7,8} {8,8} {9,8} {10,7} {11,5} {12,7} {13,4} {14,5} {15,6} {16}' -f `
        't_s', 'v', 'wheel', 'yr', 'psi', 'att', 'cog', 'f2f', 'psi-f2f', 'att-f2f', 'imu_raw', 'iflg', 'imu_rate', 'attq', 'imuq', 'uniSD', 'state/src'
    for ($k = 0; $k -lt $n; $k += $Step) {
        if ([double]::IsNaN($f2f[$k])) { continue }
        $ts = ($d.t_ms[$k] - $t0) / 1000.0
        if ($From -ge 0 -and $ts -lt $From) { continue }
        if ($To -ge 0 -and $ts -gt $To) { continue }
        $sk = ('{0}/{1}' -f [string]$d.str.state[$k], [string]$d.str.src[$k])
        '      {0,7:N1} {1,6:N2} {2,7:N2} {3,8:N1} {4,8:N1} {5,8:N1} {6,8:N1} {7,8:N1} {8,8:N1} {9,8:N1} {10,7:N1} {11,5:N0} {12,7:N1} {13,4:N0} {14,5:N0} {15,6:N2} {16}' -f `
            $ts, (Col $d.v_mps $k), (Col $d.wheel_deg $k), (Col $d.yr $k), (Col $d.psi_deg $k), `
            (Col $d.att_hdg_deg $k), (Col $d.cog_deg $k), $f2f[$k], `
            (Wrap180 ((Col $d.psi_deg $k) - $f2f[$k])), (Wrap180 ((Col $d.att_hdg_deg $k) - $f2f[$k])), `
            (Col $d.imu_hdg_raw $k), (Col $d.imu_flags $k), (Col $d.imurate $k), (Col $d.att_q $k), (Col $d.imu_q $k), (Col $d.uni_hdgsd $k), $sk
    }
    '   Summe: {0} Slams, {1} Frames mit |yr| > 60 Grad/s (Modell-Spike)' -f $slams.Count, (@($d.yr | Where-Object { [math]::Abs($_) -gt 60 }).Count)
    '   IMU-Gierrate im MODELL (imu_flags Bit4): {0} Frames ({1:N1}%)   |imurate| p50 {2:N1} max {3:N1} Grad/s   |yr| dort p50 {4:N1} Grad/s' -f `
        $nImu, (100.0 * $nImu / [math]::Max(1, $n)), (Pct $imL 0.5), (($imL | Measure-Object -Maximum).Maximum), (Pct $yrL 0.5)
}
