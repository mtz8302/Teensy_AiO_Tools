$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$la0 = $d.lat[0]*0.0174532925

# SITZUNGEN TRENNEN: t_ms startet beim Reboot neu -> fallendes t = neue Sitzung.
$seg = New-Object System.Collections.Generic.List[object]
$b = 0
for ($i=1;$i -lt $d.n;$i++){
  if ($d.t[$i] -lt $d.t[$i-1] - 1000){ $seg.Add([pscustomobject]@{a=$b;b=$i-1}); $b=$i }
}
$seg.Add([pscustomobject]@{a=$b;b=$d.n-1})

"16-00: {0} Sitzungen, {1} Saetze, Spalten fixQ=Index {2}" -f $seg.Count,$d.n,([array]::IndexOf($d.names,'fixQ'))
foreach ($s in $seg){
  $n=$s.b-$s.a+1
  $q=@{}; for($i=$s.a;$i -le $s.b;$i++){ $k=[int]$d.fixQ[$i]; $q[$k]=1+$q[$k] }
  $maxStep=0.0; $maxAt=-1; $sumStep=0.0
  for($i=$s.a+1;$i -le $s.b;$i++){
    $dn=($d.lat[$i]-$d.lat[$i-1])*111320.0; $de=($d.lon[$i]-$d.lon[$i-1])*111320.0*[math]::Cos($la0)
    $st=[math]::Sqrt($dn*$dn+$de*$de); $sumStep+=$st
    if ($st -gt $maxStep){ $maxStep=$st; $maxAt=$i }
  }
  "  Sitzung {0}: t {1,6:N1} .. {2,6:N1} s  n={3,5}  v_p50 {4,4:N2}  mittl.Schritt {5,4:N2} m  max Schritt {6,5:N2} m @ t={7:N1}s (fixQ {8})" -f `
    ($seg.IndexOf($s)+1),($d.t[$s.a]/1000),($d.t[$s.b]/1000),$n,(Pct @($d.v_mps[$s.a..$s.b]) 0.5),($sumStep/[math]::Max(1,$n-1)),$maxStep,($d.t[$maxAt]/1000),$d.fixQ[$maxAt]
  $keys=@($q.Keys | Sort-Object)
  "      fixQ-Verteilung: " + (($keys | ForEach-Object { "fixQ=$_ : $($q[$_])" }) -join '  ')
}
