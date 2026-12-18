param([Parameter(Mandatory=$true)][string]$Path,
      [Parameter(Mandatory=$true)][string]$OutCsv)

$c = [System.IO.File]::ReadAllText($Path)
$lines = $c -split [regex]::Escape('<\r><\n>')

$blocks = New-Object System.Collections.Generic.List[object]
$cur = $null
$curEnd = -1
$orphanBlocks = 0
$overlapReuse = 0

foreach ($l in $lines) {
    if ($l -match 'HPR buffer dump starting: (\d+) lines, last sample at t=(\d+)ms') {
        $cur = New-Object System.Collections.Generic.List[object]
        $curEnd = [int64]$Matches[2]
        continue
    }
    if ($l -like 'HBUF,*') {
        if ($null -eq $cur) {
            # Block started before the log window - its end time is unknown.
            $orphanBlocks++
            continue
        }
        $f = $l.Split(',')
        if ($f.Count -lt 17) { continue }
        $s = [pscustomobject]@{
            dt    = [int]$f[1];  hdg = [int]$f[2];  roll = [int]$f[3]; qf = [int]$f[4]
            fixQ  = [int]$f[5];  sats = [int]$f[6]; hdop = [int]$f[7]; spd = [int]$f[8]
            cog   = [int]$f[9];  steer = [int]$f[10]; cmd = [int]$f[11]
            dN    = [int]$f[12]; dE = [int]$f[13]; pwm = [int]$f[14]
            st    = [int]$f[15]; gd = [int]$f[16]
        }
        $cur.Add($s) | Out-Null
        continue
    }
    if ($l -match 'HPR buffer dump (complete|ABANDONED)') {
        if ($null -ne $cur -and $cur.Count -gt 0 -and $curEnd -gt 0) {
            $blocks.Add([pscustomobject]@{ end = $curEnd; samples = $cur }) | Out-Null
        }
        $cur = $null
        $curEnd = -1
        continue
    }
}

# Assign absolute ms to each sample: walk backwards from the last sample.
$rows = @{}
foreach ($b in $blocks) {
    $t = [int64]$b.end
    for ($i = $b.samples.Count - 1; $i -ge 0; $i--) {
        $s = $b.samples[$i]
        if (-not $rows.ContainsKey($t)) {
            $s | Add-Member -NotePropertyName t -NotePropertyValue $t -Force
            $rows[$t] = $s
        } else {
            $overlapReuse++
        }
        if ($i -gt 0) { $t -= [int64]$b.samples[$i].dt }
    }
}

$sorted = $rows.Values | Sort-Object t
$sbOut = New-Object System.Text.StringBuilder
[void]$sbOut.AppendLine('t,dt,hdg100,roll100,qf,fixQ,sats,hdop10,spdCmS,cog100,steer100,cmd100,dNcm,dEcm,pwm,st,gd')
foreach ($s in $sorted) {
    [void]$sbOut.AppendLine("$($s.t),$($s.dt),$($s.hdg),$($s.roll),$($s.qf),$($s.fixQ),$($s.sats),$($s.hdop),$($s.spd),$($s.cog),$($s.steer),$($s.cmd),$($s.dN),$($s.dE),$($s.pwm),$($s.st),$($s.gd)")
}
[System.IO.File]::WriteAllText($OutCsv, $sbOut.ToString())

"FILE      : $(Split-Path $Path -Leaf)"
"blocks used: $($blocks.Count)   orphan-blocks skipped: $orphanBlocks   duplicate samples: $overlapReuse"
"merged samples: $($sorted.Count)"
if ($sorted.Count -gt 0) {
    "time span  : $($sorted[0].t) .. $($sorted[-1].t) ms  ($([math]::Round(($sorted[-1].t - $sorted[0].t)/1000.0,1)) s)"
}
