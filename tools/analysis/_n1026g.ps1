$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$e = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-11*").FullName
"16-11: Verteilung von az_src bei v>1 (0=none 1=att 2=proj 3=fix2fix 4=cog 5=imuhdg 6=deadreck):"
$c=@{}
for ($i=0;$i -lt $e.n;$i++){ if($e.v_mps[$i] -lt 1){continue}; $k=[int]$e.az_src[$i]; if($c.ContainsKey($k)){$c[$k]++}else{$c[$k]=1} }
foreach($k in ($c.Keys|Sort-Object)){ "   src {0}: {1,5} ({2,4:N0}%)" -f $k,$c[$k],(100.0*$c[$k]/($c.Values|Measure-Object -Sum).Sum) }
"
Frames mit src=3 (fix2fix): wie weit ist f2f von travel und von az_out?"
$df=@(); $da=@(); $revc=0; $n3=0
for ($i=0;$i -lt $e.n;$i++){ if($e.v_mps[$i] -lt 1 -or $e.az_src[$i] -ne 3 -or $e.travel[$i] -eq 0 -or $e.f2f_deg[$i] -eq 0){continue}; $n3++; if($e.rev[$i] -ne 0){$revc++}; $df += [math]::Abs((Wrap180 ($e.f2f_deg[$i]-$e.travel[$i]))); $da += [math]::Abs((Wrap180 ($e.az_out[$i]-($e.travel[$i]-88)))) }
function P([double[]]$x,[double]$q){ if($x.Count -eq 0){return [double]::NaN}; $s=@($x|Sort-Object); return $s[[int][Math]::Floor($q*($s.Count-1))] }
"   n={0}  |f2f-travel| p50 {1,6:N1} p90 {2,6:N1}   |az_out-(travel-88)| p50 {3,5:N1} p90 {4,5:N1}   rev=1 in {5} Frames" -f $n3,(P $df 0.5),(P $df 0.9),(P $da 0.5),(P $da 0.9),$revc
"
Beispielframes (t, rev, dirchg, dirdev, travel, f2f, az_out, psi):"
$c2=0
for ($k=0;$k -lt $e.n -and $c2 -lt 6;$k++){ if($e.az_src[$k] -ne 3 -or $e.v_mps[$k] -lt 1 -or $e.f2f_deg[$k] -eq 0){continue}; "   t={0,7:N1} rev={1} dirchg={2} dirdev={3,5:N1} travel={4,6:N1} f2f={5,6:N1} az_out={6,6:N1} psi={7,6:N1}" -f ($e.t[$k]/1000),$e.rev[$k],$e.dirchg[$k],$e.dirdev[$k],$e.travel[$k],$e.f2f_deg[$k],$e.az_out[$k],$e.psi_deg[$k]; $c2++ }
