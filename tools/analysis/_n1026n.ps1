$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
function P([double[]]$x,[double]$q){ if($x.Count -eq 0){return [double]::NaN}; $s=@($x|Sort-Object); return $s[[int][Math]::Floor($q*($s.Count-1))] }
$exe = Join-Path $Root ".pio\build\sim\program.exe"
$f = (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-13*").FullName
$out = Join-Path $env:TEMP "_rp13.txt"
if (Test-Path $out) { Remove-Item $out -Force }
$p = Start-Process -FilePath $exe -ArgumentList "`"$f`"", "`"$out`"", "127.0.0.1", "nofeed" -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $env:TEMP "_rp13.log")
$null = $p.WaitForExit(120000)
$d = Read-HrLog $out
$rG=@(); $src=@{}
for ($i=5;$i -lt $d.n;$i++){
  $k=[int]$d.az_src[$i]; if($src.ContainsKey($k)){$src[$k]++}else{$src[$k]=1}
  if ($d.v_mps[$i] -lt 1.0){continue}
  $dd=($d.t[$i]-$d.t[$i-5])/1000.0; if($dd -le 0.2 -or $dd -gt 2){continue}
  $rG += [math]::Abs((Wrap180 ($d.az_out[$i]-$d.az_out[$i-5])))/$dd
}
"16-13 SIM nach P1: Rate p99 {0,5:N1} max {1,6:N1} | Quellen: {2}" -f (P $rG 0.99), ($rG|Measure-Object -Maximum).Maximum, (($src.GetEnumerator()|Sort-Object Name|ForEach-Object{"{0}:{1:N0}%" -f $_.Key,(100.0*$_.Value/$d.n)}) -join ' ')
