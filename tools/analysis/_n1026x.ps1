$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
foreach ($pat in @('2026-10-26 16-07*','2026-10-26 16-11*')){
  $f = Get-ChildItem -Path $Root -File -Filter $pat | Select-Object -First 1
  if ($null -eq $f) { "kein Log fuer $pat"; continue }
  $d = Read-HrLog $f.FullName
  $zeroG = @(); $nzG = @()
  for($i=0;$i -lt $d.n;$i++){
    if ([math]::Abs($d.gps_a[$i]) -lt 1e-6) { $zeroG += [int]$d.wq[$i] } else { $nzG += [int]$d.wq[$i] }
  }
  $z0 = @($zeroG | Where-Object { $_ -eq 0 }).Count
  $n0 = @($nzG | Where-Object { $_ -eq 0 }).Count
  "{0,-22} gps_a=0: n={1,5} (wq=0: {2,5})   gps_a!=0: n={3,5} (wq=0: {4,5})" -f $f.Name.Substring(0,20),$zeroG.Count,$z0,$nzG.Count,$n0
}
