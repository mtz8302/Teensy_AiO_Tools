$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la = $d.pub_lat[0]*0.0174532925
$ri = -1
for ($i=1;$i -lt $d.n;$i++){ if ($d.t[$i] -lt $d.t[$i-1]) { $ri = $i; break } }
"Reset gefunden bei Index {0} (t {1:N1} s -> {2:N1} s)" -f $ri, ($d.t[$ri-1]/1000), ($d.t[$ri]/1000)
function P([double[]]$x,[double]$q){ if($x.Count -eq 0){return [double]::NaN}; $s=@($x|Sort-Object); return $s[[int][Math]::Floor($q*($s.Count-1))] }
foreach ($p in @(@("A vor Reboot ",0,$ri), @("B nach Reboot",$ri,$d.n))){
  $r=@(); $v=@()
  for ($i=$p[1]+1;$i -lt $p[2];$i++){
    if ($d.v_mps[$i] -gt 0.5) { $v += $d.v_mps[$i] }
    $dd=($d.t[$i]-$d.t[$i-1])/1000.0; if($dd -le 0 -or $dd -gt 5){continue}
    if ($d.pub_lat[$i] -eq 0 -or $d.v_mps[$i] -le 0.5){continue}
    $dn=($d.pub_lat[$i]-$d.pub_lat[$i-1])*111320.0; $de=($d.pub_lon[$i]-$d.pub_lon[$i-1])*111320.0*[math]::Cos($la)
    $r += ([math]::Sqrt($dn*$dn+$de*$de)/($d.v_mps[$i]*$dd))
  }
  "{0}: n={1,4} ratio p50 {2,6:N3} p90 {3,6:N3} | v p50 {4,5:N2} m/s max {5,5:N2}" -f $p[0],$r.Count,(P $r 0.5),(P $r 0.9),(P $v 0.5),($v|Measure-Object -Maximum).Maximum
}
