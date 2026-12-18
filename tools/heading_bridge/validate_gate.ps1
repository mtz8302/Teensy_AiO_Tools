param([Parameter(Mandatory=$true)][string]$Csv,
      # Body heading = logged azimuth + this value - the SAME convention and value
      # as AgOpenGPS' "dual heading offset". Read the real value off the logs as
      # the NEGATIVE of field mnt (mnt = az - direction of travel), i.e. -90 here
      # means "antenna baseline pointed 90 deg left of the vehicle".
      [double]$MountOffsetDeg = -90.0,
      [double]$MaxRollAbs = 25.0,
      [double]$MaxRollStep = 8.0,
      [double]$MaxHdgStep = 5.0,
      [double]$HdgPerSpeed = 12.0,
      [double]$CogX = 25.0)

$rows = @()
foreach ($l in [System.IO.File]::ReadLines($Csv)) {
    if ($l -like 't,*') { continue }
    $f = $l.Split(',')
    if ($f.Count -lt 17) { continue }
    $rows += [pscustomobject]@{
        t = [int64]$f[0]; dt = [double]$f[1]; hdg = [double]$f[2] / 100.0
        roll = [double]$f[3] / 100.0; qf = [int]$f[4]; sats = [int]$f[6]
        spd = [double]$f[8] / 100.0; cog = [double]$f[9] / 100.0
    }
}
function Wrap([double]$a) { while ($a -gt 180) { $a -= 360 } while ($a -lt -180) { $a += 360 } return $a }
$n = $rows.Count
$mask = @(1, 2, 4, 5, 8, 9)

$rej = @{}          # reason -> count
$kept = 0
$detected = 0       # rejected AND a real artefact (|dPsi| > 5 deg/100ms)
$missed = 0         # artefact that passed the gate
$falsePos = 0       # rejected but clearly harmless
$artefacts = 0
$prev = $null
foreach ($r in $rows) {
    if ($null -eq $prev) { $prev = $r; continue }
    $dt100 = $r.dt / 100.0
    if ($dt100 -le 0) { $dt100 = 1.0 }
    $dPsi = [math]::Abs((Wrap (($r.hdg + $MountOffsetDeg) - ($prev.hdg + $MountOffsetDeg))))
    $dRoll = [math]::Abs($r.roll - $prev.roll)
    $isArtefact = ($dPsi -gt 5.0)
    if ($isArtefact) { $artefacts++ }

    $reason = 'none'
    if (-not ($mask -contains $r.qf)) { $reason = 'qf' }
    elseif ($r.qf -eq 0 -and $r.sats -eq 0 -and $r.hdg -eq 0 -and $r.roll -eq 0) { $reason = 'zeroed' }
    elseif ([math]::Abs($r.roll) -gt $MaxRollAbs) { $reason = 'rollEnv' }
    elseif ($dRoll -gt ($MaxRollStep * [math]::Max(0.2, $dt100))) { $reason = 'rollStep' }
    elseif ($dPsi -gt (($MaxHdgStep + $HdgPerSpeed * $r.spd * 0.1) * [math]::Max(0.2, $dt100))) { $reason = 'hdgStep' }
    elseif ($r.spd -gt 1.5 -and [math]::Abs((Wrap (($r.hdg + $MountOffsetDeg) - $r.cog))) -gt $CogX) { $reason = 'cogX' }

    if ($reason -eq 'none') {
        $kept++
        if ($isArtefact) { $missed++ }
    } else {
        if ($rej.ContainsKey($reason)) { $rej[$reason]++ } else { $rej[$reason] = 1 }
        if ($isArtefact) { $detected++ } else { $falsePos++ }
    }
    $prev = $r
}
"FILE $(Split-Path $Csv -Leaf)  frames=$n"
"artefacts (|dPsi|>5deg/100ms) = $artefacts"
$reasons = ($rej.GetEnumerator() | Sort-Object Name | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join '  '
"rejected by reason:  $reasons"
"kept=$kept  detected=$detected  missed=$missed  falsePositives=$falsePos"
