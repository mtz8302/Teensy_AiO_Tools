$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la0 = $d.lat[0]*0.0174532925
$t0=80.6; $t1=82.6
"t[s]  fixQ sats hdop sigM uHdgsd | rohSchritt pubSchritt publim | pub-roh(m) dN/dE | nmea_dif az_src pc_ok pc_rej bdev roll"
for ($i=1;$i -lt $d.n;$i++){
  $ts=$d.t[$i]/1000.0
  if ($ts -lt $t0 -or $ts -gt $t1){ continue }
  if ($d.t[$i] -lt $d.t[$i-1]){ continue }   # Sitzungsgrenze
  # nur Sitzung 2 (v_p50 1,45): an der Geschwindigkeit erkennbar
  if ($d.v_mps[$i] -gt 2.5){ continue }
  $dn=($d.pub_lat[$i]-$d.lat[$i])*111320.0; $de=($d.pub_lon[$i]-$d.lon[$i])*111320.0*[math]::Cos($la0)
  " {0,5:N1} {1,3} {2,3} {3,4:N1} {4,4:N1} {5,6:N1} | {6,7:N3} {7,8:N3} {8,6:N2} | {9,7:N2} {10,6:N2}/{11,6:N2} | {12,7:N2} {13,4} {14,4} {15,5} {16,5:N1} {17,5:N1}" -f `
    $ts,$d.fixQ[$i],$d.sats[$i],$d.hdop[$i],$d.pos_sigma_m[$i],$d.uni_hdgsd[$i],$d.raw_step[$i],$d.pub_step[$i],$d.publim[$i],`
    [math]::Sqrt($dn*$dn+$de*$de),$dn,$de,$d.nmea_dif[$i],$d.az_src[$i],$d.pc_ok[$i],$d.pc_rej[$i],$d.baseline_dev_pct[$i],$d.roll_deg[$i]
}
