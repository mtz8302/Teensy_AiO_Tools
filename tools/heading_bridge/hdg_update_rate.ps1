param([string]$Filter = '*9-42*')

# Is the reference heading updated at the log rate, or is it HELD (stale) between
# receiver fixes? For the geometric test this matters: a held heading makes the chord
# over a window UNDER-estimate the yaw rate of a steady turn, which looks exactly like
# a wheel angle scale that is too large (measured run-to-run spread 0.60...1.10 on the
# same machine, worst under trees). Counts consecutive-frame heading increments that
# are exactly zero while the machine is in a turn.
# Columns: 11 wheel, 12 psi, 13 sigma, 16 state

function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

$f = (Get-ChildItem -Path . -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'no log found'; exit 1 }
$t = [System.IO.File]::ReadAllText($f)
$L = $t -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$ts = New-Object System.Collections.Generic.List[double]
$ps = New-Object System.Collections.Generic.List[double]
$ws = New-Object System.Collections.Generic.List[double]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 31 -or $g[16] -ne 'LIVE') { continue }
    $ts.Add([double]$g[1]); $ps.Add([double]$g[12]); $ws.Add([double]$g[11])
}
if ($ts.Count -lt 100) { 'too few frames'; exit 1 }

# All frames: how often does psi not move at all between two 100 ms samples?
$zeroAll = 0
$dAll = New-Object System.Collections.Generic.List[double]
for ($i = 1; $i -lt $ts.Count; $i++) {
    $d = [math]::Abs((Wrap180 ($ps[$i] - $ps[$i-1])))
    $dAll.Add($d)
    if ($d -lt 0.0005) { $zeroAll++ }
}
# During a turn (10 frame chord > 5 deg/s): the heading MUST move every frame
$zeroTurn = 0; $nTurn = 0; $dTurn = New-Object System.Collections.Generic.List[double]
for ($i = 10; $i -lt $ts.Count; $i++) {
    $dt = ($ts[$i] - $ts[$i-10]) / 1000.0
    if ($dt -lt 0.5) { continue }
    $rate = [math]::Abs((Wrap180 ($ps[$i] - $ps[$i-10]))) / $dt
    if ($rate -lt 5.0) { continue }
    $nTurn++
    $d = [math]::Abs((Wrap180 ($ps[$i] - $ps[$i-1])))
    $dTurn.Add($d)
    if ($d -lt 0.0005) { $zeroTurn++ }
}
Write-Host ('== ' + (Split-Path $f -Leaf) + ('   LIVE frames {0}' -f $ts.Count))
Write-Host ('   all LIVE frames : |d psi/100 ms| p50 {0:N3} p90 {1:N3} deg   frozen frames (exactly 0) {2:N1} %' -f `
    (Pct $dAll 0.5), (Pct $dAll 0.9), (100.0 * $zeroAll / $dAll.Count))
Write-Host ('   during a turn   : |d psi/100 ms| p50 {0:N3} p90 {1:N3} deg   frozen frames (exactly 0) {2:N1} % of {3}' -f `
    (Pct $dTurn 0.5), (Pct $dTurn 0.9), (100.0 * $zeroTurn / $nTurn), $nTurn)
Write-Host '   (frozen frames during a turn = the heading is HELD between receiver updates,'
Write-Host '    so a window chord under-estimates the yaw rate and fakes a scale error)'
