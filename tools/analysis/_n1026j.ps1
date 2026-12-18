$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$feld = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-13*").FullName
$sim  = Read-HrLog "$env:TEMP\_sim1613.txt"
function P([double[]]$x,[double]$q){ if($x.Count -eq 0){return [double]::NaN}; $s=@($x|Sort-Object); return $s[[int][Math]::Floor($q*($s.Count-1))] }
"Feld: {0} Saetze | Sim: {1} Saetze" -f $feld.n, $sim.n
$n = [Math]::Min($feld.n, $sim.n)
$daz=@(); $rateS=@(); $rateF=@()
for ($i=5;$i -lt $n;$i++){
  $daz += [math]::Abs((Wrap180 ($sim.az_out[$i]-$feld.az_out[$i])))
  $dd=($feld.t[$i]-$feld.t[$i-5])/1000.0; if($dd -le 0.2 -or $dd -gt 2){continue}
  $rateF += [math]::Abs((Wrap180 ($feld.az_out[$i]-$feld.az_out[$i-5])))/$dd
  $rateS += [math]::Abs((Wrap180 ($sim.az_out[$i]-$sim.az_out[$i-5])))/$dd
}
"|az_out Sim - Feld|: p50 {0,5:N1} p90 {1,5:N1} (n={2})" -f (P $daz 0.5),(P $daz 0.9),$daz.Count
"Rate 0,5 s: Feld p99 {0,5:N1} max {1,6:N1} | Sim p99 {2,5:N1} max {3,6:N1}" -f (P $rateF 0.99),($rateF|Measure-Object -Maximum).Maximum,(P $rateS 0.99),($rateS|Measure-Object -Maximum).Maximum
$srcF=@{}; $srcS=@{}
for ($i=0;$i -lt $n;$i++){ foreach($pair in @(@($srcF,$feld),@($srcS,$sim))){ $k=[int]$pair[1].az_src[$i]; if($pair[0].ContainsKey($k)){$pair[0][$k]++}else{$pair[0][$k]=1} } }
"Quellen Feld: " + (($srcF.GetEnumerator()|Sort-Object Name|ForEach-Object{"{0}:{1:N0}%" -f $_.Key,(100.0*$_.Value/$n)}) -join ' ')
"Quellen Sim : " + (($srcS.GetEnumerator()|Sort-Object Name|ForEach-Object{"{0}:{1:N0}%" -f $_.Key,(100.0*$_.Value/$n)}) -join ' ')
