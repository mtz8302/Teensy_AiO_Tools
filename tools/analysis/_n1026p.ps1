$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la0 = $d.lat[0]*0.0174532925
$i0 = 0; for ($i=0;$i -lt $d.n;$i++){ if ($d.t[$i] -ge 58000){ $i0=$i; break } }
"ab t={0:N1}s | Schritt = roher Positionsschritt, erlaubt = 2*v*dt+0,15" -f ($d.t[$i0]/1000)
"     t[s] fixQ | Schritt erlaubt | dN     dE  | bdev  posSig hdop hdgsd  cr_resid pc_ok pc_rej"
for ($i=$i0;$i -lt $d.n;$i+=3){
  if ($d.t[$i] -gt 83000){break}
  $dd=($d.t[$i]-$d.t[$i-1])/1000.0; if($dd -le 0){$dd=0.1}
  $dn=($d.lat[$i]-$d.lat[$i-1])*111320.0; $de=($d.lon[$i]-$d.lon[$i-1])*111320.0*[math]::Cos($la0)
  $st=[math]::Sqrt($dn*$dn+$de*$de); $al=2.0*$d.v_mps[$i]*$dd+0.15
  $dnT=($d.lat[$i]-$d.lat[$i0])*111320.0; $deT=($d.lon[$i]-$d.lon[$i0])*111320.0*[math]::Cos($la0)
  "   {0,6:N1}  {1,2}  | {2,6:N2} {3,6:N2} | {4,6:N1} {5,6:N1} | {6,5:N1} {7,5:N1} {8,4:N1} {9,5:N2} | {10,7:N2}  {11}  {12}" -f ($d.t[$i]/1000),$d.fixQ[$i],$st,$al,$dnT,$deT,$d.baseline_dev_pct[$i],$d.pos_sigma_m[$i],$d.hdop[$i],$d.uni_hdgsd[$i],$d.cr_resid[$i],$d.pc_ok[$i],$d.pc_rej[$i]
}
