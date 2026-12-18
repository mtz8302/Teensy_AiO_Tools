param([double]$L = 2.14, [double]$Slack = 2.0, [double]$Margin = 2.0, [double]$PathF = 1.25,
      [double]$Fallback = 15.0, [double]$MarginRate = 2.0, [double]$Relax = 4.0)
# The rate limiter as BUILT: prints the bound and the step it allows, for the cases
# that matter, plus the time a wrong state needs to catch up (with persistence).
$DEG = 57.29577951308232
function Allowed([double]$v, [double]$wheel, [double]$pathRate, [bool]$wqOk) {
    $w = if ($wqOk) { [math]::Abs($wheel) + $Slack } else { $Fallback }
    $a = $DEG * $v * [math]::Tan($w * 0.017453292519943295) / $L + $Margin
    if ([math]::Abs($pathRate) -gt 0.5) {
        $p = $PathF * [math]::Abs($pathRate) + $Margin
        if ($p -gt $a) { $a = $p }
    }
    return $a
}
Write-Host ("L={0} m  slack={1} deg  margin={2} deg/s  pathFactor={3}" -f $L, $Slack, $Margin, $PathF)
Write-Host ("{0,-42} {1,10} {2,12} {3,12}" -f 'case', 'allowed', 'per 100 ms', 'a 2 deg peak ->')
$cases = @(
    @{ n = 'straight, 1.5 m/s, wheel 0'; v = 1.5; w = 0.0; p = 0.0; q = $true; pk = 2.0 },
    @{ n = 'straight, 2 m/s, wheel 0'; v = 2.0; w = 0.0; p = 0.0; q = $true; pk = 2.0 },
    @{ n = 'straight, 8 m/s, wheel 0'; v = 8.0; w = 0.0; p = 0.0; q = $true; pk = 5.0 },
    @{ n = 'straight, 8 m/s, wheel 2 deg'; v = 8.0; w = 2.0; p = 0.0; q = $true; pk = 5.0 },
    @{ n = 'turn 20 deg, 2 m/s, no path'; v = 2.0; w = 20.0; p = 0.0; q = $true; pk = 2.0 },
    @{ n = 'turn 20 deg, 2 m/s, path 20/s'; v = 2.0; w = 20.0; p = 20.0; q = $true; pk = 2.0 },
    @{ n = 'wq<30 fallback, 2 m/s'; v = 2.0; w = 0.0; p = 0.0; q = $false; pk = 2.0 },
    @{ n = 'wq<30 fallback, 2 m/s, path 20'; v = 2.0; w = 0.0; p = 20.0; q = $false; pk = 2.0 }
)
foreach ($c in $cases) {
    $a = Allowed $c.v $c.w $c.p $c.q
    $step = $a * 0.1
    $pass = if ($step -lt $c.pk) { $step } else { $c.pk }
    Write-Host ("{0,-42} {1,8:N2}/s {2,10:N2} deg {3,10:N2} deg" -f $c.n, $a, $step, $pass)
}
Write-Host ""
Write-Host "--- a genuinely wrong state must still catch up (persistence, same direction) ---"
foreach ($err in @(5.0, 20.0)) {
    foreach ($v in @(2.0, 8.0)) {
        $a = Allowed $v 0.0 0.0 $true
        $tPlain = $err / $a
        $tRelax = $err / ($a * $Relax)
        Write-Host ("  {0,4:N0} deg error at {1,3:N1} m/s: {2,5:N1} s without relax (plain bound)  ->  {3,4:N1} s after 1 s persistence (x{4:N0})" -f `
            $err, $v, $tPlain, $tRelax, $Relax)
    }
}
Write-Host "  (the re-seed at |innov| > reseedBeyondDeg = 120 deg bypasses the limiter entirely)"