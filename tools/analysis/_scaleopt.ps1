param([string]$Match = '2026-10-04', [double]$WB = 2.14, [double]$WinS = 10.0, [double]$MinV = 1.0)
. "$PSScriptRoot\HrLog.ps1"
$script:StrCols = @('src', 'state', 'rej', 'roll_src')
$DEG = 57.29577951308232
function Col($arr, [int]$i) { if ($null -eq $arr) { return [double]::NaN }; return [double]$arr[$i] }
# =================================================================================
# _scaleopt.ps1 - WIEVIEL dreht das Modell zu viel?  Replay der Modell-Drehung aus den
# LOG-DATEN (v, wheel) gegen die Attitude-Wahrheit (Dual-Heading), in Fenstern von WinS
# Sekunden - integriert, nicht pro Frame, damit Attitude-Rauschen (0,2 Grad/Frame) und
# einzelne Ausreisser nicht durchschlagen.
#
#   dModell(f) = sum( 57.29578 * v * tan(f*wheel) / L * dt )     f = Skalenfaktor
#   dWahrheit  = att(Ende) - att(Anfang)   (die Attitude dreht MIT der Karosserie)
#   residual   = dModell - dWahrheit
#   -> RMS ueber alle Fenster, Minimum ueber f = der gesuchte Faktor.
#   f = 1,0 ist der heutige Zustand (Config::steerScale = 1,0, applyLearnedSteerScale = false).
# =================================================================================
$factors = @(0.6, 0.65, 0.7, 0.75, 0.8, 0.85, 0.9, 0.95, 1.0, 1.05, 1.1, 1.15, 1.2, 1.3, 1.4)
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 400) { continue }
    $n = $d.n
    # Fenster: laufend neu starten, solange Attitude gueltig (att > 0.001) und v >= MinV
    $wI = New-Object System.Collections.Generic.List[int]
    $wJ = New-Object System.Collections.Generic.List[int]
    $wD = New-Object System.Collections.Generic.List[double]
    $i = 0
    while ($i -lt ($n - 1)) {
        $tStart = $d.t_ms[$i]
        $ok = $true; $j = $i
        while (($j -lt $n) -and ((($d.t_ms[$j] - $tStart) / 1000.0) -lt $WinS)) {
            $att = Col $d.att_hdg_deg $j
            if (($att -lt 0.001) -or ($d.rev[$j] -ne 0) -or ((Col $d.v_mps $j) -lt $MinV)) { $ok = $false; break }
            $j++
        }
        if ($ok -and (($j - $i) -gt 20) -and ((($d.t_ms[$j - 1] - $tStart) / 1000.0) -gt ($WinS * 0.7))) {
            $dw = Wrap180 ((Col $d.att_hdg_deg ($j - 1)) - (Col $d.att_hdg_deg $i))
            $wI.Add($i); $wJ.Add($j - 1); $wD.Add($dw)
            $i = $j
        } else { $i++ }
    }
    $dwAbs = @($wD | ForEach-Object { [math]::Abs($_) })
    ''; '================ {0}   ({1} Fenster a {2:N0} s, L = {3:N2} m, dWahrheit |p50| {4:N2} Grad)' -f `
        $f.Name, $wI.Count, $WinS, $WB, (Pct $dwAbs 0.5)
    if ($wI.Count -lt 5) { '   zu wenig Fenster'; continue }
    $best = [double]::NaN; $bestRms = [double]::MaxValue
    $line = ''
    foreach ($fa in $factors) {
        $sq = 0.0; $nn = 0
        for ($x = 0; $x -lt $wI.Count; $x++) {
            $sum = 0.0; $tPrev = $d.t_ms[$wI[$x]]
            for ($j = $wI[$x]; $j -le $wJ[$x]; $j++) {
                $dt = ($d.t_ms[$j] - $tPrev) / 1000.0; $tPrev = $d.t_ms[$j]
                if ($dt -le 0.001 -or $dt -gt 0.5) { continue }
                $sum += $DEG * (Col $d.v_mps $j) * [math]::Tan($fa * (Col $d.wheel_deg $j) / $DEG) / $WB * $dt
            }
            $r = Wrap180 ($sum - $wD[$x])
            $sq += $r * $r; $nn++
        }
        $rms = [math]::Sqrt($sq / [math]::Max(1, $nn))
        $line += (' {0:N2}:{1,5:N1}' -f $fa, $rms)
        if ($rms -lt $bestRms) { $bestRms = $rms; $best = $fa }
        if ($line.Length -gt 60) { '   RMS(deg) ' + $line; $line = '' }
    }
    if ($line.Length -gt 0) { '   RMS(deg) ' + $line }
    '   -> bester Faktor {0:N2} (RMS {1:N1} Grad)   bei f = 1,00: siehe oben   => effektive Wheelbase {2:N2} m' -f $best, $bestRms, ($WB / $best)
}
