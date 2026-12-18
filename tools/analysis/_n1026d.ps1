$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
$f = (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-13*").FullName
$raw = [IO.File]::ReadAllText($f).Replace("<\r><\n>", "`n")
$d = Read-HrLog $f
$evs = @()
foreach ($m in [regex]::Matches($raw, "\[(\d+):(\d+):(\d+\.\d+)\] WARN/GNSS: HeadingBridge: heading RE-SEEDED by ([\d\.]+) deg \(was ([\d\.]+), attitude ([\d\.]+) deg")) {
  $sec = [int]$m.Groups[1].Value*3600 + [int]$m.Groups[2].Value*60 + [double]$m.Groups[3].Value
  $evs += [pscustomobject]@{ sec=$sec; d=[double]$m.Groups[4].Value; was=[double]$m.Groups[5].Value; att=[double]$m.Groups[6].Value }
}
"RE-SEEDED: {0} Ereignisse, {1:N1}...{2:N1} s" -f $evs.Count, $evs[0].sec, $evs[$evs.Count-1].sec
"
WER HAT RECHT? Vergleich bei den Re-Seed-Frames (Lage=uni_hdg, Wahrheit=travel aus Positionen):"
$difTravAtt=@(); $difTravPsi=@(); $difTravAz=@(); $difTravOld=@()
foreach ($e in $evs) {
  $i = 0; $best = 1e9
  for ($k=0;$k -lt $d.n;$k++){ $dt=[math]::Abs($d.t[$k]/1000.0 - $e.sec); if($dt -lt $best){$best=$dt;$i=$k} }
  if ($best -gt 0.3) { continue }
  if ($d.travel[$i] -eq 0) { continue }
  $difTravAtt += [math]::Abs((Wrap180 ($d.travel[$i] - $d.uni_hdg[$i])))
  $difTravPsi += [math]::Abs((Wrap180 ($d.travel[$i] - $d.psi_deg[$i])))
  $difTravAz  += [math]::Abs((Wrap180 ($d.travel[$i] - ($d.az_out[$i]+88))))
  $difTravOld += [math]::Abs((Wrap180 ($d.travel[$i] - $e.was)))
}
function P([double[]]$x,[double]$q){ if($x.Count -eq 0){return [double]::NaN}; $s=@($x|Sort-Object); return $s[[int][math]::Floor($q*($s.Count-1))] }
"  n={0}  |travel-uni_hdg| p50 {1,6:N1} p90 {2,6:N1}" -f $difTravAtt.Count, (P $difTravAtt 0.5), (P $difTravAtt 0.9)
"         |travel-psi|     p50 {0,6:N1} p90 {1,6:N1}" -f (P $difTravPsi 0.5), (P $difTravPsi 0.9)
"         |travel-az_out-88| p50 {0,6:N1} p90 {1,6:N1}" -f (P $difTravAz 0.5), (P $difTravAz 0.9)
"         |travel-was|     p50 {0,6:N1} p90 {1,6:N1}" -f (P $difTravOld 0.5), (P $difTravOld 0.9)
"
Beispiel-Frames (5 um den ersten Re-Seed):"
$e=$evs[0]; $i=0; $best=1e9
for ($k=0;$k -lt $d.n;$k++){ $dt=[math]::Abs($d.t[$k]/1000.0-$e.sec); if($dt -lt $best){$best=$dt;$i=$k} }
"     t[s]   v  travel  uni_hdg  psi   az_out  f2f  rev dirchg  bdev  cr_resid  hdgsd"
for ($k=[math]::Max(0,$i-3); $k -le [math]::Min($d.n-1,$i+3); $k++){
  "   {0,7:N1} {1,4:N1} {2,7:N1} {3,7:N1} {4,6:N1} {5,7:N1} {6,6:N1}  {7,2}  {8,2}   {9,6:N1} {10,7:N2} {11,5:N2}" -f ($d.t[$k]/1000),$d.v_mps[$k],$d.travel[$k],$d.uni_hdg[$k],$d.psi_deg[$k],$d.az_out[$k],$d.f2f_deg[$k],$d.rev[$k],$d.dirchg[$k],$d.baseline_dev_pct[$k],$d.cr_resid[$k],$d.uni_hdgsd[$k]
}
