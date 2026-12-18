param([Parameter(Mandatory=$true)][string]$Csv,
      [double]$MaxStepMargin = 2.0, [double]$StepNoiseM = 0.15,
      [double]$MinDispM = 0.5, [double]$MinStraight = 0.90)

$rows = @()
foreach ($l in [System.IO.File]::ReadLines($Csv)) {
    if ($l -like 't,*') { continue }
    $f = $l.Split(',')
    if ($f.Count -lt 17) { continue }
    $rows += [pscustomobject]@{ t=[int64]$f[0]; dt=[double]$f[1]; qf=[int]$f[4]; fixQ=[int]$f[5];
        spd=[double]$f[8]/100.0; cog=[double]$f[9]/100.0
        dN=[double]$f[12]/100.0; dE=[double]$f[13]/100.0 }
}
$n = $rows.Count
function Wrap([double]$a) { while ($a -gt 180) { $a -= 360 } while ($a -lt -180) { $a += 360 } return $a }

# --- ungefiltert: Richtung vom momentanen Schritt (dN/dE des Samples) --------
# --- gefiltert  : Referenzfenster mit Sprungtest und Straightness ------------
$rawD = New-Object System.Collections.Generic.List[double]
$rawC = New-Object System.Collections.Generic.List[double]
$filtD = New-Object System.Collections.Generic.List[double]
$filtC = New-Object System.Collections.Generic.List[double]
$spikes = 0
$steps = 0
$refN = 0.0; $refE = 0.0; $refSet = $false; $refArc = 0.0

$cumN = 0.0; $cumE = 0.0
$prevN = 0.0; $prevE = 0.0; $havePrev = $false
$sinceFixMs = 0.0
foreach ($r in $rows) {
    $stepN = $r.dN; $stepE = $r.dE
    $step = [math]::Sqrt($stepN*$stepN + $stepE*$stepE)
    # Wall-clock time since the last VALID fix (mirrors now - lastPosMs im Modul):
    # bei ungueltigen Fixes bleibt der letzte gueltige Fix als Referenz erhalten,
    # damit der erste Fix nach der Luecke trotzdem geprueft wird.
    if ($r.fixQ -le 0) { $refSet = $false; $sinceFixMs += $r.dt; continue }
    $dt = $sinceFixMs / 1000.0; $sinceFixMs = 0.0
    if ($dt -le 0.01) { $dt = 0.1 }
    $steps++
    if ($havePrev) {
        $dtUse = 0.1
        if ($dt -lt 5.0) { $dtUse = $dt }
        $allowed = $MaxStepMargin * $r.spd * $dtUse + $StepNoiseM
        if ($step -gt $allowed) {
            $spikes++
            $refSet = $false
            $refArc = 0.0
        }
    }

    # ungefilterte Richtung aus diesem Einzelschritt gegen COG
    if ($step -gt 0.15 -and $r.spd -gt 0.5) {
        $h = [math]::Atan2($stepE, $stepN) * 180.0 / [math]::PI
        $rawD.Add([math]::Abs((Wrap ($h - $r.cog)))) | Out-Null
        $rawC.Add($r.cog) | Out-Null
    }

    if (-not $refSet) { $refN = $cumN; $refE = $cumE; $refSet = $true; $refArc = 0.0 }
    else { $refArc += $step }
    $netN = $cumN - $refN; $netE = $cumE - $refE
    $range = [math]::Sqrt($netN*$netN + $netE*$netE)
    $straight = if ($refArc -gt 0.01) { $range / $refArc } else { 1.0 }
    if ($range -ge $MinDispM -and $straight -ge $MinStraight) {
        $h = [math]::Atan2($netE, $netN) * 180.0 / [math]::PI
        $filtD.Add([math]::Abs((Wrap ($h - $r.cog)))) | Out-Null
        $filtC.Add($r.cog) | Out-Null
        $refN = $cumN; $refE = $cumE        # Rebase
        $refArc = 0.0
    }
    $cumN += $stepN; $cumE += $stepE
    $prevN = $stepN; $prevE = $stepE; $havePrev = $true
}
function Pct($l,[double]$p) { if ($l.Count -eq 0) { return 0.0 }; $s=$l|Sort-Object; return $s[[int][math]::Min($s.Count-1,[math]::Floor($s.Count*$p))] }
"FILE $(Split-Path $Csv -Leaf)  samples=$n  Schritte=$steps  Sprungtests verworfen=$spikes"
"  Einzelschritt-Richtung vs COG : n=$($rawD.Count)  p50=$('{0:N2}' -f (Pct $rawD 0.5))  p90=$('{0:N2}' -f (Pct $rawD 0.9))  max=$('{0:N2}' -f ($rawD|Measure-Object -Maximum).Maximum)"
"  0.5-m-Fenster (mit Gate)      : n=$($filtD.Count)  p50=$('{0:N2}' -f (Pct $filtD 0.5))  p90=$('{0:N2}' -f (Pct $filtD 0.9))  max=$('{0:N2}' -f ($filtD|Measure-Object -Maximum).Maximum)"
