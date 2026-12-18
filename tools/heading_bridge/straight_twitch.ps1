param([string]$Log, [double]$MinV = 2.0, [double]$Straight = 5.0, [int]$BinSec = 10)
# Final table for the operator's question: heading twitches while driving STRAIGHT
# (|path turn rate| <= Straight deg/s AND |wheel| <= 5 deg) with the wheel standing
# still. Split by wq (does P1b apply?) and by guidance (is a self-amplifying loop
# even possible?) - the operator's point: without autosteer there can be none.
#   d_az  = az_out step per 100 ms (what AOG receives)
#   exc   = |d_az| beyond what the path turn explains
#   d_att = raw dual heading step (receiver), d_lead = lead step (smoothing + yaw rate)
$t = [IO.File]::ReadAllText((Resolve-Path $Log))
$L = $t -split '<\r><\n>', 0, 'SimpleMatch'
$ROWS = New-Object System.Collections.Generic.List[object]
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $ROWS.Add([pscustomobject]@{
            t = [double]$g[1] / 1000.0; lat = [double]$g[2]; lon = [double]$g[3]
            v = [double]$g[4]; cog = [double]$g[5]; att = [double]$g[6]; hdQ = [int]$g[8]
            wheel = [double]$g[11]; psi = [double]$g[12]; src = $g[15]; st = $g[16]
            az = [double]$g[49]; guid = [int]$g[52]; yr = [double]$g[56]; wq = [double]$g[57]
            dAz = 0.0; dAtt = 0.0; dPsi = 0.0; dWheel = 0.0; dLead = 0.0
            pathRate = [double]::NaN; exc = [double]::NaN
        })
}
function W([double]$x) { while ($x -gt 180) { $x -= 360 }; while ($x -lt -180) { $x += 360 }; return $x }
function Med($a) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor(0.5 * ($s.Count - 1))] }
function Pc($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return [double]::NaN }; return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function F($x) { if ([double]::IsNaN($x)) { return '  n/a' }; return ('{0,6:N2}' -f $x) }
$dLat = 111320.0
for ($i = 1; $i -lt $ROWS.Count; $i++) {
    $dt = $ROWS[$i].t - $ROWS[$i - 1].t
    if ($dt -le 0.02 -or $dt -gt 0.5) { $dt = 0.1 }
    $ROWS[$i].dAz = (W ($ROWS[$i].az - $ROWS[$i - 1].az)) / $dt * 0.1
    $ROWS[$i].dPsi = (W ($ROWS[$i].psi - $ROWS[$i - 1].psi)) / $dt * 0.1
    $ROWS[$i].dAtt = (W ($ROWS[$i].att - $ROWS[$i - 1].att)) / $dt * 0.1
    $ROWS[$i].dWheel = ($ROWS[$i].wheel - $ROWS[$i - 1].wheel) / $dt * 0.1
    $leadNow = (W (($ROWS[$i].psi - 90.0) - $ROWS[$i].az))
    $leadPrev = (W (($ROWS[$i - 1].psi - 90.0) - $ROWS[$i - 1].az))
    $ROWS[$i].dLead = (W ($leadNow - $leadPrev)) / $dt * 0.1
    if ($i -ge 5 -and ($i + 5) -lt $ROWS.Count) {
        $mn = 111320.0 * [math]::Cos($ROWS[$i].lat * [math]::PI / 180.0)
        $dxB = ($ROWS[$i].lon - $ROWS[$i - 5].lon) * $mn; $dyB = ($ROWS[$i].lat - $ROWS[$i - 5].lat) * $dLat
        $dxA = ($ROWS[$i + 5].lon - $ROWS[$i].lon) * $mn; $dyA = ($ROWS[$i + 5].lat - $ROWS[$i].lat) * $dLat
        if ([math]::Sqrt($dxB * $dxB + $dyB * $dyB) -gt 0.25 -and [math]::Sqrt($dxA * $dxA + $dyA * $dyA) -gt 0.25) {
            $dirB = [math]::Atan2($dxB, $dyB) * 180.0 / [math]::PI
            $dirA = [math]::Atan2($dxA, $dyA) * 180.0 / [math]::PI
            $dtW = $ROWS[$i + 5].t - $ROWS[$i - 5].t
            if ($dtW -gt 0.5) {
                $ROWS[$i].pathRate = (W ($dirA - $dirB)) / $dtW
                $ROWS[$i].exc = [math]::Abs($ROWS[$i].dAz) - [math]::Abs($ROWS[$i].pathRate * 0.1)
            }
        }
    }
}
# straight + wheel standing still
$sel = @($ROWS | Where-Object {
        $_.v -ge $MinV -and (-not [double]::IsNaN($_.exc)) -and
        [math]::Abs($_.pathRate) -le $Straight -and [math]::Abs($_.wheel) -le 5.0
    })
Write-Host ("===== {0}   straight driving, v>={1} m/s, |pathRate|<={2} deg/s, |wheel|<=5 deg" -f (Split-Path $Log -Leaf), $MinV, $Straight)
Write-Host ("  total judged frames: {0}" -f $sel.Count)
Write-Host ""
Write-Host ("{0,-30} {1,6} {2,8} {3,8} {4,8} {5,8} {6,8} {7,7} {8,7}" -f `
    'group', 'n', 'd_az p50', 'd_az p90', 'd_az max', 'exc p90', 'exc max', 'd_att90', 'd_lead90')
$groups = @(
    @{ name = 'guid=0, wq>=30 (P1b off)  '; f = { param($x) $x.guid -eq 0 -and $x.wq -ge 30 } },
    @{ name = 'guid=0, wq<30  (P1b on)   '; f = { param($x) $x.guid -eq 0 -and $x.wq -lt 30 } },
    @{ name = 'guid=1, wq>=30 (P1b off)  '; f = { param($x) $x.guid -eq 1 -and $x.wq -ge 30 } },
    @{ name = 'guid=1, wq<30  (P1b on)   '; f = { param($x) $x.guid -eq 1 -and $x.wq -lt 30 } }
)
foreach ($gr in $groups) {
    $ss = @($sel | Where-Object { & $gr.f $_ })
    if ($ss.Count -eq 0) { Write-Host ("{0}    no frames" -f $gr.name); continue }
    $az = @($ss | ForEach-Object { $_.dAz }); $ex = @($ss | ForEach-Object { $_.exc })
    $da = @($ss | ForEach-Object { [math]::Abs($_.dAtt) }); $dl = @($ss | ForEach-Object { [math]::Abs($_.dLead) })
    Write-Host ("{0} {1,6} {2,8} {3,8} {4,8} {5,8} {6,8} {7,7} {8,7}" -f `
        $gr.name, $ss.Count, (F (Med $az)), (F (Pc $az 0.9)), (F ((@($az | ForEach-Object { [math]::Abs($_) }) | Measure-Object -Maximum).Maximum)), `
        (F (Pc $ex 0.9)), (F ((@($ex | ForEach-Object { [math]::Abs($_) }) | Measure-Object -Maximum).Maximum)), `
        (F (Pc $da 0.9)), (F (Pc $dl 0.9)))
}
Write-Host ""
Write-Host "--- where are the worst twitches on straight driving (top 12) ---------------"
Write-Host ("{0,7} {1,5} {2,5} {3,8} {4,7} {5,7} {6,7} {7,7} {8,6} {9,5} {10,5} {11}" -f `
    't', 'v', 'wq', 'exc', 'd_az', 'd_att', 'd_psi', 'd_lead', 'wheel', 'guid', 'hdQ', 'src/state')
foreach ($rw in ($sel | Sort-Object -Property exc -Descending | Select-Object -First 12)) {
    Write-Host ("{0,7:N1} {1,5:N2} {2,5:N0} {3,8:N2} {4,7:N2} {5,7:N2} {6,7:N2} {7,7:N2} {8,6:N1} {9,5} {10,5} {11}" -f `
        $rw.t, $rw.v, $rw.wq, $rw.exc, $rw.dAz, $rw.dAtt, $rw.dPsi, $rw.dLead, $rw.wheel, $rw.guid, $rw.hdQ, ('{0}/{1}' -f $rw.src, $rw.st))
}