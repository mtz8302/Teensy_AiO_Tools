param([string]$Filter = '*14-17*', [double]$From = 0, [double]$To = 9999, [double]$Bin = 2.0,
      [switch]$Notes, [double]$NoteWindow = 3.0)

# Trace of the bridge state in time bins (to follow a suspicion like "the wheel angle
# zero was still wrong at the beginning" or "the estimator walked to its clamp") plus
# the NOTICE/event lines around the moments where the published heading stepped.
# Columns (0-based): 1 t, 2 lat, 3 lon, 4 v, 5 cog, 6 att, 8 qf, 10 fixQ, 11 wheel,
#   12 psi, 13 sigma, 14 bias, 15 src, 16 state, 22 mount, 23 sc, 39 dirdev,
#   49 az_out, 50 aog_tgt, 51 pwm, 52 guid, 53 sc_b, 54 mdev, 55 mgate
function Pct($a, [double]$p) { $s = @($a | Sort-Object); if ($s.Count -eq 0) { return 0 }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))] }
function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

$f = (Get-ChildItem -Path . -File -Filter $Filter | Sort-Object LastWriteTime -Descending | Select-Object -First 1).FullName
if (-not $f) { 'log not found'; exit 1 }
$txt = [System.IO.File]::ReadAllText($f)
$L = $txt -split '<\\r><\\n>|<\\r>|<\\n>|\r?\n|\r'
$r = New-Object System.Collections.Generic.List[object]
foreach ($l in $L) {
    if (-not $l.StartsWith('HR,')) { continue }
    $g = $l.Split(',')
    if ($g.Count -lt 56) { continue }
    $r.Add([pscustomobject]@{
        t=[double]$g[1]; lat=[double]$g[2]; lon=[double]$g[3]; v=[double]$g[4]; cog=[double]$g[5]
        att=[double]$g[6]; qf=[int]$g[8]; fixQ=[int]$g[10]; wheel=[double]$g[11]; psi=[double]$g[12]
        sig=[double]$g[13]; bias=[double]$g[14]; src=$g[15]; state=$g[16]; mount=[double]$g[22]
        sc=[double]$g[23]; dirdev=[double]$g[39]; az=[double]$g[49]; guid=[int]$g[52]
        scb=[double]$g[53]; mdev=[double]$g[54]; mgate=[int]$g[55] })
}
$n = $r.Count
if ($n -lt 50) { 'too few frames'; exit 1 }
$t0 = $r[0].t
Write-Host ('== ' + (Split-Path $f -Leaf) + ('   {0} HR frames   showing t = {1:N0} ... {2:N0} s' -f $n, $From, $To))
Write-Host '     t_s state  src     v  wheel    cog    att    psi    az_out  bias   sc   sc_b   mount  mdev  qf  gd'
$b = $From
while ($b -lt $To) {
    $seg = @($r | Where-Object { (($_.t - $t0) / 1000.0) -ge $b -and (($_.t - $t0) / 1000.0) -lt ($b + $Bin) })
    if ($seg.Count -ge 2) {
        $srcs = ($seg | Group-Object src | Sort-Object Count -Descending | Select-Object -First 1).Name
        $sts = ($seg | Group-Object state | Sort-Object Count -Descending | Select-Object -First 1).Name
        Write-Host ('   {0,6:N1} {1,-6} {2,-6} {3,4:N2} {4,6:N1} {5,6:N1} {6,6:N1} {7,6:N1} {8,7:N1} {9,6:N1} {10,5:N2} {11,5:N1} {12,7:N1} {13,5:N1} {14,3} {15,2}' -f `
            $b, $sts, $srcs, (Pct ($seg | ForEach-Object { $_.v }) 0.5), (Pct ($seg | ForEach-Object { $_.wheel }) 0.5),
            (Pct ($seg | ForEach-Object { $_.cog }) 0.5), (Pct ($seg | ForEach-Object { $_.att }) 0.5),
            (Pct ($seg | ForEach-Object { $_.psi }) 0.5), (Pct ($seg | ForEach-Object { $_.az }) 0.5),
            (Pct ($seg | ForEach-Object { $_.bias }) 0.5), (Pct ($seg | ForEach-Object { $_.sc }) 0.5),
            (Pct ($seg | ForEach-Object { $_.scb }) 0.5), (Pct ($seg | ForEach-Object { $_.mount }) 0.5),
            (Pct ($seg | ForEach-Object { $_.mdev }) 0.5), (Pct ($seg | ForEach-Object { $_.qf }) 0.5),
            (Pct ($seg | ForEach-Object { $_.guid }) 0.5))
    }
    $b += $Bin
}

if ($Notes) {
    # which logged EVENT coincides with a heading step? (the re-entry ramps, the
    # position fall-back and the gate's own lines are all reported there)
    Write-Host ''
    Write-Host ('   heading steps >= 1.0 deg per 100 ms and the events within +/- {0:N0} s:' -f $NoteWindow)
    $stepT = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $n; $i++) {
        if ($r[$i].state -ne 'LIVE') { continue }
        $dAz = [math]::Abs((Wrap180 ($r[$i].az - $r[$i - 1].az)))
        if ($dAz -ge 1.0 -and [math]::Abs($r[$i].wheel - $r[$i - 1].wheel) -le 0.5) {
            $stepT.Add((($r[$i].t - $t0) / 1000.0))
        }
    }
    Write-Host ('   {0} such steps' -f $stepT.Count)
    $notes = @($L | Where-Object { $_ -match '\\[\\d\\d:\\d\\d:\\d\\d' -and $_ -notlike 'HR,*' })
    foreach ($st in ($stepT | Select-Object -First 12)) {
        Write-Host ('   --- heading step at t = {0:N1} s' -f $st)
        foreach ($nt in $notes) {
            $mm = [regex]::Match($nt, '\\[([0-9:.]+)\\]\\s*(\\S+)\\s+([^:]+):\\s*(.*)')
            if (-not $mm.Success) { continue }
            $hh = $mm.Groups[1].Value.Split(':')
            if ($hh.Count -lt 3) { continue }
            $sec = [double]$hh[0] * 3600 + [double]$hh[1] * 60 + [double]$hh[2]
            if ([math]::Abs($sec - $st) -le $NoteWindow) {
                Write-Host ('       {0}  {1}' -f $mm.Groups[1].Value, $mm.Groups[4].Value.Substring(0, [math]::Min(110, $mm.Groups[4].Value.Length)))
            }
        }
    }
}
