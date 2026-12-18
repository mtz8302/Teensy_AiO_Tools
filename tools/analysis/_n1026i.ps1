$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
function P([double[]]$x,[double]$q){ if($x.Count -eq 0){return [double]::NaN}; $s=@($x|Sort-Object); return $s[[int][Math]::Floor($q*($s.Count-1))] }
foreach ($f in Get-ChildItem -Path $Root -File -Filter "2026-10-26*" | Sort-Object Name){
  $d = Read-HrLog $f.FullName
  $la = $d.pub_lat[0]*0.0174532925
  $r=@(); $veh=@()
  for ($i=1;$i -lt $d.n;$i++){
    $dd=($d.t[$i]-$d.t[$i-1])/1000.0; if($dd -le 0 -or $dd -gt 5){continue}
    if ($d.pub_lat[$i] -eq 0 -or $d.v_mps[$i] -le 0.5){continue}
    $dn=($d.pub_lat[$i]-$d.pub_lat[$i-1])*111320.0; $de=($d.pub_lon[$i]-$d.pub_lon[$i-1])*111320.0*[math]::Cos($la)
    $r += ([math]::Sqrt($dn*$dn+$de*$de)/($d.v_mps[$i]*$dd)); $veh += ($dn/$dd)
  }
  "{0,-28} ratio p50 {1,5:N3} | vsc_n p50 {2,4:N0} | vscale p50 {3,5:N3} | v p50 {4,5:N2} u. Schritt/dt p50 {5,5:N2}" -f $f.Name.Substring(0,[Math]::Min(26,$f.Name.Length)), (P $r 0.5), (P (@($d.vsc_n|Sort-Object)) 0.5), (P (@($d.vscale|Sort-Object)) 0.5), (P (@($d.v_mps|Sort-Object)) 0.5), (P (@($veh|ForEach-Object{[math]::Abs($_)})|Sort-Object) 0.5)
}
