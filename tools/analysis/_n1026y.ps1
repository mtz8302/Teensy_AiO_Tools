$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
"Spalten da: " + (($d.PSObject.Properties.Name | Where-Object { $_ -in @("nmea_dif","rev","dirchg","az_src","ant_lead","art_half","vsc_n","proj_upd") }) -join ", ")
$la = $d.pub_lat[0]*0.0174532925
$b = @{}
for ($i=1;$i -lt $d.n;$i++){
  if ($d.pub_lat[$i] -eq 0 -or $d.v_mps[$i] -le 0.5){continue}
  $dd=($d.t[$i]-$d.t[$i-1])/1000.0; if($dd -le 0 -or $dd -gt 5){continue}
  $dn=($d.pub_lat[$i]-$d.pub_lat[$i-1])*111320.0; $de=($d.pub_lon[$i]-$d.pub_lon[$i-1])*111320.0*[math]::Cos($la)
  $st=[math]::Sqrt($dn*$dn+$de*$de); $k=[int](($d.t[$i]-$d.t[0])/10000)
  if(-not $b.ContainsKey($k)){$b[$k]=@()}; $b[$k]+=($st/($d.v_mps[$i]*$dd))
}
"ratio step/(v*dt) je 10-s-Fenster (16-00):"
foreach($k in ($b.Keys|Sort-Object)){ $s=@($b[$k]|Sort-Object); "  {0,3}-{1,3}s n={2,4} p50 {3,5:N3}" -f ($k*10),($k*10+10),$s.Count,$s[[int]($s.Count*0.5)] }
"
Rohwerte (erste 8 Frames mit v>1):"
$c=0
for ($i=1;$i -lt $d.n -and $c -lt 8;$i++){
  if ($d.v_mps[$i] -le 1){continue}
  $dd=($d.t[$i]-$d.t[$i-1])/1000.0; if($dd -le 0){continue}
  $dn=($d.pub_lat[$i]-$d.pub_lat[$i-1])*111320.0; $de=($d.pub_lon[$i]-$d.pub_lon[$i-1])*111320.0*[math]::Cos($la)
  $st=[math]::Sqrt($dn*$dn+$de*$de)
  "  t={0,7:N1} v={1,5:N2} dt={2,5:N3} step={3,5:N3} step/dt={4,5:N2} fixQ={5} src={6}" -f ($d.t[$i]/1000),$d.v_mps[$i],$dd,$st,($st/$dd),$d.fixQ[$i],$d.az_src[$i]
  $c++
}
