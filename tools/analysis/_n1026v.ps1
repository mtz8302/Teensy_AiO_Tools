# P6-Variante B: publizierte Position = Fix NUR bei fixQ 4, sonst Streckenzug (v * cog).
# Diese Variante greift da, wo der Fehler ENTSTEHT (Float-Epoche), nicht erst beim Ruecksprung.
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la0 = $d.lat[0]*0.0174532925
$mLat = 111320.0; $mLon = 111320.0*[math]::Cos($la0)
$ri=-1; for ($i=1;$i -lt $d.n;$i++){ if ($d.t[$i] -lt $d.t[$i-1]-1000){ $ri=$i; break } }

$gN=0.0; $gE=0.0; $have=$false; $pN=0.0; $pE=0.0
$nGate=0; $maxRun=0.0; $runStart=-1.0; $maxStep=0.0; $maxStepAt=0.0
$maxDev=0.0; $devAt=0.0; $nResume=0
$resumes = New-Object System.Collections.Generic.List[double]
$wasGated=$false
"Reboot bei t={0:N1} s -> Sitzung 2, {1} Saetze" -f ($d.t[$ri]/1000),($d.n-$ri)
"  t[s]    v fixQ  gatedSchritt  |gated-roh|  Ereignis"
for ($i=$ri+1;$i -lt $d.n;$i++){
  $ts=$d.t[$i]/1000.0
  if ($ts -lt 76.0){ continue }
  if ($ts -gt 92.0){ break }
  $dt=($d.t[$i]-$d.t[$i-1])/1000.0; if ($dt -le 0 -or $dt -gt 1.0){ continue }
  $v=$d.v_mps[$i]
  $rN=($d.lat[$i]-$d.lat[0])*$mLat; $rE=($d.lon[$i]-$d.lon[0])*$mLon
  if (-not $have){ $gN=$rN; $gE=$rE; $pN=$rN; $pE=$rE; $have=$true; continue }
  $gate = ($d.fixQ[$i] -ne 4) -and ($v -gt 0.3)
  $ev=''
  if ($gate){
    if (-not $wasGated){ $runStart=$ts }
    $wasGated=$true; $nGate++
    $hr=$d.cog_deg[$i]*0.0174532925
    $gN += [math]::Cos($hr)*$v*$dt; $gE += [math]::Sin($hr)*$v*$dt
    $ev='DR'
    $r=$ts-$runStart; if ($r -gt $maxRun){ $maxRun=$r }
  } else {
    if ($wasGated){
      $jump=[math]::Sqrt(($rN-$gN)*($rN-$gN)+($rE-$gE)*($rE-$gE))
      $resumes.Add($jump); $nResume++
      $ev=('Rueckkehr: Fix {0:N2} m neben dem Streckenzug' -f $jump)
      if ($jump -gt $maxStep){ $maxStep=$jump; $maxStepAt=$ts }
    }
    $gN=$rN; $gE=$rE; $wasGated=$false
    $st=[math]::Sqrt(($rN-$pN)*($rN-$pN)+($rE-$pE)*($rE-$pE))
    if (-not $ev.StartsWith('Rueckkehr') -and $st -gt $maxStep){ $maxStep=$st; $maxStepAt=$ts }
  }
  $dev=[math]::Sqrt(($rN-$gN)*($rN-$gN)+($rE-$gE)*($rE-$gE))
  if ($dev -gt $maxDev){ $maxDev=$dev; $devAt=$ts }
  if ($ev.Length -gt 0){ " {0,5:N1} {1,5:N2} {2,4}  {3,12:N3}  {4,10:N2}  {5}" -f $ts,$v,$d.fixQ[$i],$dev,$dev,$ev }
  $pN=$rN; $pE=$rE
}
""
"ERGEBNIS Variante B (fixQ-Gate, 16-00 Sitzung 2):"
"  gated Frames            : {0}   laengste DR-Strecke {1:N1} s" -f $nGate,$maxRun
"  Rueckkehr-Ereignisse    : {0}  {1}" -f $nResume, $(if($nResume -gt 0){ 'Spruenge: ' + (($resumes | ForEach-Object { '{0:N2} m' -f $_ }) -join ', ') } else { '' })
"  groesster Schritt       : {0:N2} m bei t={1:N1} s   (Roh: 2,65 m bei 81,7 s)" -f $maxStep,$maxStepAt
"  max Abweichung DR<->Fix : {0:N2} m bei t={1:N1} s" -f $maxDev,$devAt
