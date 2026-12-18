# P6-Probe OHNE Firmwareaenderung: das Ring-Urteil auf die PUBLIZIERTE Position anwenden.
# Regel wie PositionHistoryService:  Schritt > 2*v*dt + 0,15 m  ->  nicht uebernehmen, sondern
# entlang des Kurss (cog) mit v weiterschreiben (= Streckenzug statt Sprung). Kommt der Fix
# 300 ms lang innerhalb 0,25 m, wird EINMAL hart neu verankert ("halten, dann harter Sprung").
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la0 = $d.lat[0]*0.0174532925
$mLat = 111320.0; $mLon = 111320.0*[math]::Cos($la0)

# Sitzung 2 finden (die mit dem 81,7-s-Sprung)
$ri=-1; for ($i=1;$i -lt $d.n;$i++){ if ($d.t[$i] -lt $d.t[$i-1]-1000){ $ri=$i; break } }
"Reboot bei Index {0} (t {1:N1} -> {2:N1} s), Sitzung 2 = {3} Saetze" -f $ri,($d.t[$ri-1]/1000),($d.t[$ri]/1000),($d.n-$ri)

$MARGIN=0.15; $PLATEAU=0.25; $PLATEAU_MS=300
$gN=0.0; $gE=0.0; $haveG=$false
$fixHoldN=0.0; $fixHoldE=0.0; $holdStart=-1.0
$nHold=0; $maxHold=0.0; $maxHoldAt=0.0; $maxPubStep=0.0; $maxPubStepAt=0.0
$nSnap=0; $snapSteps = New-Object System.Collections.Generic.List[double]
$sumDev=0.0; $nDev=0
"  t[s]    rohStep  lim   gatedStep  |gated-roh|  Ereignis"
for ($i=$ri+1;$i -lt $d.n;$i++){
  $ts=$d.t[$i]/1000.0
  if ($ts -lt 76.0){ continue }
  if ($ts -gt 90.0){ break }
  $v=$d.v_mps[$i]; $dt=($d.t[$i]-$d.t[$i-1])/1000.0
  if ($dt -le 0 -or $dt -gt 1.0){ continue }
  $rN=($d.lat[$i]-$d.lat[0])*$mLat; $rE=($d.lon[$i]-$d.lon[0])*$mLon
  $ev=''
  if (-not $haveG){ $gN=$rN; $gE=$rE; $haveG=$true; continue }
  $dN=$rN-$gN; $dE=$rE-$gE
  $stepRoh=[math]::Sqrt((($d.lat[$i]-$d.lat[$i-1])*$mLat)*($d.lat[$i]-$d.lat[$i-1])*$mLat + (($d.lon[$i]-$d.lon[$i-1])*$mLon)*(($d.lon[$i]-$d.lon[$i-1])*$mLon))
  $lim = 2.0*$v*$dt + $MARGIN
  $gap=[math]::Sqrt($dN*$dN+$dE*$dE)
  if ($gap -gt $lim){
    # HALTEN: entlang cog mit v*dt weiterschreiben
    if ($holdStart -lt 0){ $holdStart=$ts; $fixHoldN=$rN; $fixHoldE=$rE }
    $nHold++
    $hr=$d.cog_deg[$i]*0.0174532925
    $gN += [math]::Cos($hr)*$v*$dt; $gE += [math]::Sin($hr)*$v*$dt
    $ev='HALTEN'
    $hd=$ts-$holdStart
    if ($hd -gt $maxHold){ $maxHold=$hd; $maxHoldAt=$ts }
    # Plateau? Fix bleibt 300 ms innerhalb 0,25 m -> hart neu verankern
    $pN=$rN-$fixHoldN; $pE=$rE-$fixHoldE
    if ([math]::Sqrt($pN*$pN+$pE*$pE) -le $PLATEAU -and $hd*1000.0 -ge $PLATEAU_MS){
      $snap=[math]::Sqrt(($rN-$gN)*($rN-$gN)+($rE-$gE)*($rE-$gE))
      $snapSteps.Add($snap); $nSnap++
      $gN=$rN; $gE=$rE; $holdStart=-1.0
      $ev=('SNAP {0:N2} m' -f $snap)
    }
  } else {
    $st=[math]::Sqrt($dN*$dN+$dE*$dE)
    if ($st -gt $maxPubStep){ $maxPubStep=$st; $maxPubStepAt=$ts }
    $gN=$rN; $gE=$rE; $holdStart=-1.0
  }
  $dev=[math]::Sqrt(($rN-$gN)*($rN-$gN)+($rE-$gE)*($rE-$gE))
  if ($dev -gt 0.05){ $sumDev+=$dev; $nDev++ }
  if ($ev.Length -gt 0 -or $stepRoh -gt 0.8){
    $gatedStep = 0.0
    if ($stepRoh -le $lim) { $gatedStep = $stepRoh }
    " {0,5:N1} {1,8:N3} {2,5:N2}  {3,9:N3}  {4,9:N2}  {5}" -f $ts,$stepRoh,$lim,$gatedStep,$dev,$ev
  }
}
""
"ERGEBNIS P6-Probe (16-00, Sitzung 2, t 76-90 s):"
"  gehaltene Frames        : {0}" -f $nHold
"  laengste Haltestrecke   : {0:N1} s (bei t={1:N1} s)" -f $maxHold,$maxHoldAt
"  harte Neu-Anker (SNAP)  : {0}  {1}" -f $nSnap, $(if($nSnap -gt 0){ 'Groessen: ' + (($snapSteps | ForEach-Object { '{0:N2} m' -f $_ }) -join ', ') } else { '' })
"  groesster GATED-Schritt : {0:N2} m bei t={1:N1} s   (Roh waere 2,65 m bei 81,7 s)" -f $maxPubStep,$maxPubStepAt
"  mittlere Abweichung gated<->roh waehrend Halten: {0:N2} m" -f ($sumDev/[math]::Max(1,$nDev))
