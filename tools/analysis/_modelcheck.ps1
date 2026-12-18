param([string]$Match = '2026-10-04 21-0|2026-10-04 20-5', [double]$MinV = 1.0, [double]$WB = 2.14, [switch]$SkipImuRate)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src', 'roll_susp')   # imu_flags NUMERISCH
# =================================================================================
# _modelcheck.ps1 - is the MODEL's yaw rate right? The one witness that can NOT be
# fooled by the wheel angle is the ATTITUDE's own measured rotation rate.
#
#   omega_model = HR "yr"  = 57.29578 * v * tan(steerScale*wheel + bias) / L      (cpp:1856)
#   omega_truth = d(att_hdg_deg)/dt   (central difference over +-2 frames = 0.5 s,
#                                     the receiver's own dual-antenna rotation)
#
#   y = omega_model - omega_truth = (steerScale - 1) * X + delta0 * Q
#       X = 57.29578 * v * tan(wheel) / L     (per s, steerScale regressor)
#       Q = 57.29578 * v * sec^2(wheel) / L   (per s, offset regressor; cpp:1991-1994)
#   -> least squares gives BOTH errors at once:
#        a     = the residual scale error (a = 1/ratio-1: -0.27 means the model turns
#                27 % too much, i.e. the effective wheelbase is 1/(1+a) times longer)
#        c*57.3 = the wheel angle ZERO still in the model, in degrees
# The VWAS's own observer (WheelAngleFusion "VWAS zero:") compares gpsAngle against the
# encoder angle with the SAME wheelbase, so a wheelbase error cancels there - this file
# is the independent test.
# =================================================================================
$DEG = 57.29577951308232
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { Write-Host ('[skip] ' + $f.Name); continue }
    if ($null -eq $d -or $d.n -lt 200) { continue }
    $n = $d.n
    $sy = New-Object System.Collections.Generic.List[double]
    $dYv = New-Object System.Collections.Generic.List[double]   # y = model - truth
    $dXv = New-Object System.Collections.Generic.List[double]
    $dQv = New-Object System.Collections.Generic.List[double]
    $dVv = New-Object System.Collections.Generic.List[double]
    $dWv = New-Object System.Collections.Generic.List[double]
    $dTv = New-Object System.Collections.Generic.List[double]
    $nS = 0.0; $nX = 0.0; $nQ = 0.0; $nXX = 0.0; $nXQ = 0.0; $nQQ = 0.0; $nXY = 0.0; $nQY = 0.0
    for ($k = 2; $k -lt ($n - 2); $k++) {
        if ($d.rev[$k] -ne 0) { continue }
        $v = $d.v_mps[$k]; if ($v -lt $MinV) { continue }
        $w = $d.wheel_deg[$k]; if ([math]::Abs($w) -gt 40.0 -or [double]::IsNaN($w)) { continue }
        $yrk = $d.yr[$k]; if ([math]::Abs($yrk) -gt 60.0) { continue }   # Modell-Spikes ausschliessen
        if ($SkipImuRate) {
            $imf = $d.imu_flags[$k]
            if (($imf -eq $imf) -and ((([int]$imf) -band 4) -ne 0)) { continue }
        }
        $dt = ($d.t_ms[$k + 2] - $d.t_ms[$k - 2]) / 1000.0
        if ($dt -le 0.02 -or $dt -gt 1.5) { continue }
        $wa = (Wrap180 ($d.att_hdg_deg[$k + 2] - $d.att_hdg_deg[$k - 2])) / $dt
        $wm = $d.yr[$k]
        if ([math]::Abs($wa) -gt 60 -or [math]::Abs($wm) -gt 60) { continue }
        $rad = $w / $DEG
        $cs = [math]::Cos($rad)
        $sec2 = if (($cs * $cs) -gt 0.04) { 1.0 / ($cs * $cs) } else { 25.0 }
        $X = $DEG * $v * [math]::Tan($rad) / $WB
        $Q = $DEG * $v * $sec2 / $WB
        $y = $wm - $wa
        $dYv.Add($y); $dXv.Add($X); $dQv.Add($Q); $dVv.Add($v); $dWv.Add($w); $dTv.Add($wa)
        $sy.Add($wm)
        $nS++; $nX += $X; $nQ += $Q; $nXX += $X * $X; $nXQ += $X * $Q; $nQQ += $Q * $Q; $nXY += $X * $y; $nQY += $Q * $y
    }
    $mode = if ($SkipImuRate) { 'IMU-Rate-Frames AUSGESCHLOSSEN (= UM982-only Replay)' } else { 'alle Frames' }
    ''; '================ {0}   (n={1} frames with v>={2}, forward, |wheel|<=40, {3})' -f $f.Name, [int]$nS, $MinV, $mode
    if ($nS -lt 40) { '   zu wenig Daten'; continue }
    # ---- ROBUST: Integralvergleich in Lenkwinkel-Baendern ---------------------------
    # Pro Frame:  dMod = yr*dt   (was das Modell dreht)   dAtt = (att[k+1]-att[k-1])/2
    # Ueber ein Band summiert mittelt sich das Rauschen heraus, das Verhaeltnis ist dann
    # die Skalenaussage: ratio > 1 => Modell dreht zu VIEL (effektive Wheelbase laenger
    # oder Lenkwinkel/cpd zu gross), ratio < 1 => zu wenig.
    # Im Band |wheel| < 0.5 steht die Maschine gerade; das mittlere yr dort ist die
    # FALSCHE Rate, aus der sich ein Ersatz-Nullpunkt abschaetzen laesst.
    $bands = @(@(0.0, 0.5), @(0.5, 2.0), @(2.0, 5.0), @(5.0, 10.0), @(10.0, 40.0))
    '   Band |wheel|     n    sum dMod   sum dAtt    ratio    mittl. v   mittl. yr   Ersatz-Nullpunkt'
    foreach ($b in $bands) {
        $sm = 0.0; $st = 0.0; $sv = 0.0; $sy = 0.0; $nb = 0
        for ($k = 2; $k -lt ($n - 2); $k++) {
            if ($d.rev[$k] -ne 0) { continue }
            $v = $d.v_mps[$k]; if ($v -lt $MinV) { continue }
            $w = [math]::Abs($d.wheel_deg[$k])
            if ($w -lt $b[0] -or $w -ge $b[1]) { continue }
            $tf = ($d.t_ms[$k + 1] - $d.t_ms[$k - 1]) / 1000.0
            if ($tf -le 0.002 -or $tf -gt 1.0) { continue }
            $yrk = $d.yr[$k]; if ([math]::Abs($yrk) -gt 60.0) { continue }   # Modell-Spikes
            if ($SkipImuRate) {
                $imf2 = $d.imu_flags[$k]
                if (($imf2 -eq $imf2) -and ((([int]$imf2) -band 4) -ne 0)) { continue }
            }
            $dt = $tf / 2.0
            $dMod = $yrk * $dt
            $dAtt = (Wrap180 ($d.att_hdg_deg[$k + 1] - $d.att_hdg_deg[$k - 1])) / 2.0
            if ([math]::Abs($dAtt) -gt 3.0) { continue }   # Attitude-Ausreisser
            $sm += $dMod; $st += $dAtt; $sv += $v; $sy += $d.yr[$k]; $nb++
        }
        if ($nb -lt 20) { continue }
        $mv = $sv / $nb; $my = $sy / $nb
        # Rauschgrenze: die Attitude streut ~0,2 Grad pro Frame, ueber n Frames summiert
        # das zu ~0,2*sqrt(n). Ohne Signal in dieser Groessenordnung ist der Quotient Zufall.
        $nz = 0.2 * [math]::Sqrt($nb)
        $ratio = if ([math]::Abs($st) -gt (3.0 * $nz)) { $sm / $st } else { [double]::NaN }
        $flag = if ([math]::Abs($st) -gt (3.0 * $nz)) { '' } else { '  (zu wenig Signal)' }
        # Ersatz-Nullpunkt: yr = 57.3*v*tan(d0)/L  =>  d0 = atan(yr*L/(57.3*v))
        $zero = [math]::Atan($my * $WB / ($DEG * $mv)) * $DEG
        '   {0,4:N1}-{1,-4:N1} {2,7} {3,10:N1} {4,10:N1} {5,8:N2} {6,9:N2} {7,11:N2} {8,10:N2} deg  (Rauschen +-{9:N1}){10}' -f `
            $b[0], $b[1], $nb, $sm, $st, $ratio, $mv, $my, $zero, $nz, $flag
    }
    # 2x2 normal equations:  [nXX nXQ; nXQ nQQ] * [a; c] = [nXY; nQY]
    $det = $nXX * $nQQ - $nXQ * $nXQ
    if ([math]::Abs($det) -lt 1e-6) { '   singulaer (kein Lenkwinkelbereich)'; continue }
    $a = ($nXY * $nQQ - $nQY * $nXQ) / $det
    $c = ($nQY * $nXX - $nXY * $nXQ) / $det
    $resid = New-Object System.Collections.Generic.List[double]
    for ($x = 0; $x -lt $dYv.Count; $x++) {
        $resid.Add($dYv[$x] - ($a * $dXv[$x] + $c * $dQv[$x]))
    }
    $rms = [math]::Sqrt((($resid | ForEach-Object { $_ * $_ }) | Measure-Object -Average).Average)
    '   Lenkwinkel-Bereich  p10 {0,6:N2}  p50 {1,6:N2}  p90 {2,6:N2} deg   v p50 {3,5:N2} m/s   |wheel|>2 deg: {4:N0}%' -f `
        (Pct $dWv 0.1), (Pct $dWv 0.5), (Pct $dWv 0.9), (Pct $dVv 0.5), (100.0 * (@($dWv | Where-Object { [math]::Abs($_) -gt 2 }).Count) / $dWv.Count)
    '   omega_truth(att) p50 {0,6:N2} deg/s   omega_model(yr) p50 {1,6:N2} deg/s   (model-truth) p50 {2,6:N2} deg/s' -f `
        (Pct $dTv 0.5), (Pct $sy 0.5), (Pct $dYv 0.5)
    '   FIT:  Skalenfehler a = {0,7:N3}   => effektive Wheelbase {1,5:N2} m statt {2:N2} m   (a<0: Modell dreht zu stark)' -f $a, ($WB / (1.0 + $a)), $WB
    '         Nullpunkt-Fehler  = {0,7:N2} deg  (im Modell noch enthalten; >0: Modell lenkt zu weit links)' -f ($c * $DEG)
    '         Rest-RMS = {0:N2} deg/s  (n={1}, Fit erklaert {2:N0}% der Streuung)' -f $rms, [int]$nS, `
        (100.0 * (1.0 - ($rms * $rms) / ((($dYv | ForEach-Object { $x = $_ - (Pct $dYv 0.5); $x * $x }) | Measure-Object -Average).Average)))
}
