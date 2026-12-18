$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la0 = $d.lat[0]*0.0174532925
"t[s]     v  fixQ fix_cnt pos_age gap_ms raw_st pub_st publim | geomStep | lat6 lon6      | proj_rng proj_upd"
for ($i=1;$i -lt $d.n;$i++){
  $ts=$d.t[$i]/1000.0
  if ($ts -lt 77.0 -or $ts -gt 82.0){ continue }
  if ($d.t[$i] -lt $d.t[$i-1]){ continue }
  if ($d.v_mps[$i] -gt 2.5){ continue }          # nur Sitzung 2 (langsam, Bruecke)
  $dn=($d.lat[$i]-$d.lat[$i-1])*111320.0; $de=($d.lon[$i]-$d.lon[$i-1])*111320.0*[math]::Cos($la0)
  $gs=[math]::Sqrt($dn*$dn+$de*$de)
  " {0,5:N1} {1,5:N2} {2,4} {3,5} {4,7:N0} {5,6:N0} {6,6:N3} {7,6:N3} {8,6:N2} | {9,7:N3} | {10:N7} {11:N8} | {12,7:N2} {13,8}" -f `
    $ts,$d.v_mps[$i],$d.fixQ[$i],$d.fix_cnt[$i],$d.pos_age_ms[$i],$d.gap_ms[$i],$d.raw_step[$i],$d.pub_step[$i],$d.publim[$i],$gs,`
    ($d.lat[$i]-$d.lat[0]),($d.lon[$i]-$d.lon[0]),$d.proj_rng_m[$i],$d.proj_upd[$i]
}
