$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la0 = $d.lat[0]*0.0174532925
$i0=0; for ($i=0;$i -lt $d.n;$i++){ if ($d.t[$i] -ge 66000){ $i0=$i; break } }
"t[s]  fixQ | pub-roh (m) | proj_ctk  proj_rng | nmea_dif | pc_dev pc_len | bdev"
$lastPub=0.0
for ($i=$i0;$i -lt $d.n;$i+=8){
  if ($d.t[$i] -gt 83000){break}
  $dn=($d.pub_lat[$i]-$d.lat[$i])*111320.0; $de=($d.pub_lon[$i]-$d.lon[$i])*111320.0*[math]::Cos($la0)
  $off=[math]::Sqrt($dn*$dn+$de*$de)
  "{0,5:N1}  {1,2}  | {2,7:N2} | {3,8:N3} {4,8:N2} | {5,8:N2} | {6,6:N2} {7,6:N2} | {8,5:N1}" -f ($d.t[$i]/1000),$d.fixQ[$i],$off,$d.proj_ctk_m[$i],$d.proj_rng_m[$i],$d.nmea_dif[$i],$d.pc_dev[$i],$d.pc_len[$i],$d.baseline_dev_pct[$i]
}
