$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$f = (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$d = Read-HrLog $f
$la0 = $d.pub_lat[0]*0.0174532925
# Ende der Datei = letzte 30 s
$i0 = 0
for ($i=$d.n-1;$i -gt 0;$i--){ if ($d.t[$i] -lt $d.t[$d.n-1]-30000){ $i0=$i; break } }
"Fenster: t {0:N1} .. {1:N1} s ({2} Saetze)  |  v {3:N2} m/s" -f ($d.t[$i0]/1000),($d.t[$d.n-1]/1000),($d.n-$i0),$d.v_mps[$d.n-1]
"     t[s]   v fixQ  |  roh dN/dE (m)   |  pub dN/dE (m)   |  Versatz pub-roh (m)  | az_out travel pc_ok cr_resid"
for ($i=$i0;$i -lt $d.n;$i+=5){
  $dnr=($d.lat[$i]-$d.lat[$i0])*111320.0; $der=($d.lon[$i]-$d.lon[$i0])*111320.0*[math]::Cos($la0)
  $dnp=($d.pub_lat[$i]-$d.pub_lat[$i0])*111320.0; $dep=($d.pub_lon[$i]-$d.pub_lon[$i0])*111320.0*[math]::Cos($la0)
  $ox=$dnp-$dnr; $oy=$dep-$der
  "   {0,6:N1} {1,4:N1}  {2,3}  | {3,7:N1}/{4,7:N1} | {5,7:N1}/{6,7:N1} | {7,6:N2} ({8,6:N2}) | {9,6:N1} {10,6:N1}  {11} {12,5:N2}" -f ($d.t[$i]/1000),$d.v_mps[$i],$d.fixQ[$i],$dnr,$der,$dnp,$dep,[math]::Sqrt($ox*$ox+$oy*$oy),$oy,$d.az_out[$i],$d.travel[$i],$d.pc_ok[$i],$d.cr_resid[$i]
}
