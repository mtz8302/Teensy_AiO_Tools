param([string]$Filter = '*14-17*', [double]$WheelbaseM = 2.14, [double]$MinSignalDeg = 5.0,
      [double]$WindowMaxS = 3.0, [double]$Lam = 0.99, [double]$ScaleMin = 0.6,
      [double]$ScaleMax = 2.0, [double]$OffsetMax = 6.0, [double]$CondNeed = 0.05,
      [switch]$ForwardOnly, [switch]$SteadyOnly, [int]$SteadyFrames = 10)

# Replay of the two-parameter geometry estimator on a drive, WITH and WITHOUT the
# condition guard that was added 2026-09-27 - so the fix can be judged before the next
# drive instead of after it.
#
# Window logic as in the firmware: opened at an attitude measurement, closed when the
# accumulated model heading change reaches MinSignalDeg or after WindowMaxS. Signal:
#     X = sum 57.3*v*tan(delta)/L*dt      Q = sum 57.3*v*sec^2(delta)/L*dt
#     innov = RAW heading change over the window (not against the filtered psi)
#     solve innov = (k-1)*X + b_rad*Q by 2x2 normal equations with forgetting
# Guard: if det <= CondNeed*A11*A22 the matrix is too collinear -> fall back to
#     k = 1 + (Y1 - b_rad*XQ)/XX   with the CURRENT b.
# Columns (0-based): 1 t, 4 v, 6 att, 8 qf, 10 fixQ, 11 wheel, 12 psi, 14 bias, 16 state
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

$f = (Get-ChildItem -Path . -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'log not found'; exit 1 }
$t = [System.IO.File]::ReadAllText($f)
$L = $t -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$r = New-Object System.Collections.Generic.List[object]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 53) { continue }
    $r.Add([pscustomobject]@{ t=[double]$g[1]; v=[double]$g[4]; att=[double]$g[6]; qf=[int]$g[8]
        fixQ=[int]$g[10]; wheel=[double]$g[11]; psi=[double]$g[12]; bias=[double]$g[14]; state=$g[16]
        rev=[int]$g[37] })
}
$n = $r.Count
if ($n -lt 200) { 'too few frames'; exit 1 }
$rad0 = [math]::PI / 180.0
$r57 = 57.29577951308232

foreach ($mode in @('scalar', 'corr', 'two')) {
    $A11 = 0.0; $A12 = 0.0; $A22 = 0.0; $Y1 = 0.0; $Y2 = 0.0
    $k = 1.0; $b = 0.0; $samples = 0; $guardHits = 0; $ker = New-Object System.Collections.Generic.List[double]
    $sumInnov = 0.0; $sumX = 0.0; $sumQ = 0.0; $sumAbsX = 0.0; $sumWinS = 0.0
    $X = 0.0; $Q = 0.0; $startIdx = -1; $startT = 0.0; $Yc = 0.0; $steady = 0
    for ($i = 1; $i -lt $n; $i++) {
        $dt = ($r[$i].t - $r[$i-1].t) / 1000.0
        if ($dt -le 0.02 -or $dt -gt 0.5) { continue }
        if ($r[$i].state -ne 'LIVE') { $X = 0.0; $Q = 0.0; $startIdx = -1; $steady = 0; continue }
        if ($startIdx -lt 0) { $startIdx = $i; $startT = $r[$i].t; $X = 0.0; $Q = 0.0; $steady = 0 }
        if ($SteadyOnly) {
            # A window may only contain STEADY wheel-angle data. The reported angle lags
            # the real axle (VWAS fusion), so a transient window is biased: the machine
            # yaws while the sensor still reports a small angle. That is exactly why the
            # estimator has always read 1.4...2.0 while the STEADY circle measurement
            # reads 0.86...1.10 - and why the old 1.38 was wrong.
            if ([math]::Abs($r[$i].wheel - $r[$i-1].wheel) -gt 0.5) {
                $X = 0.0; $Q = 0.0; $startIdx = $i; $startT = $r[$i].t; $steady = 0
                continue
            }
            $steady++
        }
        if ($r[$i].v -gt 0.1) {
            $d = $r[$i].wheel
            if ([math]::Abs($d) -lt 45.0) {
                $cs = [math]::Cos($d * $rad0)
                if ([math]::Abs($cs) -gt 0.2) {
                    $X += $r57 * $r[$i].v * [math]::Tan($d * $rad0) / $WheelbaseM * $dt
                    $Q += $r57 * $r[$i].v / ($cs * $cs) / $WheelbaseM * $dt
                }
            }
        }
        $closeIt = ([math]::Abs($X) -ge $MinSignalDeg) -or (($r[$i].t - $startT) / 1000.0 -ge $WindowMaxS)
        if (-not $closeIt) { continue }
        # The firmware only USES a window with a real signal; a 3 s window that
        # accumulated less than MinSignalDeg is discarded (it would be noise).
        $useIt = ([math]::Abs($X) -ge $MinSignalDeg)
        if ($SteadyOnly -and $steady -lt $SteadyFrames) { $useIt = $false }
        # A reversing window cannot be used: v is a MAGNITUDE, so the model integrates
        # the yaw in the wrong direction while the machine drives backwards.
        if ($ForwardOnly -and ($r[$i].rev -eq 1 -or $r[$startIdx].rev -eq 1)) { $useIt = $false }
        $clean = ($r[$i].fixQ -ge 4) -and $useIt
        if ($clean) {
            $innov = Wrap180 ($r[$i].att - $r[$startIdx].att)
            $sumInnov += $innov; $sumX += $X; $sumQ += $Q; $sumAbsX += [math]::Abs($X)
            $sumWinS += (($r[$i].t - $startT) / 1000.0)
            # the applied offset of this drive comes from the LOG (column 14 = the
            # filter's bias state), i.e. the same number the firmware would use
            $bRadLog = $r[$i].bias * $rad0
            $A11 = $Lam * $A11 + $X * $X
            $A12 = $Lam * $A12 + $X * $Q
            $A22 = $Lam * $A22 + $Q * $Q
            $Y1 = $Lam * $Y1 + $X * $innov
            $Y2 = $Lam * $Y2 + $Q * $innov
            $det = $A11 * $A22 - $A12 * $A12
            if ($A11 -gt 1.0) {
                if ($mode -eq 'scalar') {
                    # the historical form: through the origin, no offset handling
                    $k = 1.0 + $Y1 / $A11
                } elseif ($mode -eq 'corr') {
                    # scalar solve on the offset-corrected innovation, offset taken from
                    # the filter state (one offset estimator, not two)
                    $Yc = $Lam * $Yc + $X * ($innov - $bRadLog * $Q)
                    $k = 1.0 + $Yc / $A11
                } else {
                    # two parameters, both free (the form that ran to its clamp)
                    if ($det -gt $CondNeed * $A11 * $A22) {
                        $k = 1.0 + ($Y1 * $A22 - $Y2 * $A12) / $det
                        $b = ($A11 * $Y2 - $A12 * $Y1) / $det / $rad0
                    } else {
                        $guardHits++
                        $k = 1.0 + ($Y1 - $bRadLog * $A12) / $A11
                    }
                }
                if ($k -lt $ScaleMin) { $k = $ScaleMin }
                if ($k -gt $ScaleMax) { $k = $ScaleMax }
                if ($b -gt $OffsetMax) { $b = $OffsetMax }
                if ($b -lt -$OffsetMax) { $b = -$OffsetMax }
                $samples++
                $ker.Add($k)
            }
        }
        $X = 0.0; $Q = 0.0; $startIdx = $i; $startT = $r[$i].t
    }
    Write-Host ('   mode {0,-7}: k = {1:N3}   b = {2:N2} deg   samples {3}   guard used {4}' -f $mode, $k, $b, $samples, $guardHits)
    Write-Host ('        sums: sum(innov) = {0:N1}   sum(X) = {1:N1}   sum(Q) = {2:N0}   -> mean scale sum(innov)/sum(X) = {3:N3}' -f `
        $sumInnov, $sumX, $sumQ, $(if ([math]::Abs($sumX) -gt 1.0) { $sumInnov / $sumX } else { 0 }))
    Write-Host ('        mean |X| per window {0:N2} deg, mean window length {1:N2} s, clean windows {2}' -f `
        $(if ($samples -gt 0) { $sumAbsX / $samples } else { 0 }), $(if ($samples -gt 0) { $sumWinS / $samples } else { 0 }), $samples)
    if ($ker.Count -gt 10) {
        $s = @($ker | Sort-Object)
        Write-Host ('        k trajectory: p10 {0:N3}  p50 {1:N3}  p90 {2:N3}  (last 20: {3})' -f `
            $s[[int](0.1 * ($s.Count - 1))], $s[[int](0.5 * ($s.Count - 1))], $s[[int](0.9 * ($s.Count - 1))],
            (($ker | Select-Object -Last 20 | ForEach-Object { '{0:N2}' -f $_ }) -join ' '))
    }
}
