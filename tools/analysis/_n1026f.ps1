$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot "HrLog.ps1")
# --- 16-00: der groesste Heading-Sprung
$d = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-00*").FullName
$best=0; $bi=0
for ($i=5;$i -lt $d.n;$i++){ $dd=($d.t[$i]-$d.t[$i-5])/1000.0; if($dd -le 0.2 -or $dd -gt 2){continue}; $r=[math]::Abs((Wrap180 ($d.az_out[$i]-$d.az_out[$i-5])))/$dd; if($r -gt $best){$best=$r;$bi=$i} }
"16-00 groesster Sprung: {0:N1} Grad/s bei t={1:N1}s" -f $best, ($d.t[$bi]/1000)
"     t[s]   v  az_out  az_src  psi  att_q  fixQ  hdgsd  travel  bdev  cr_resid"
for ($k=$bi-8; $k -le $bi+4; $k++){ if($k -lt 0 -or $k -ge $d.n){continue}; if((($k-($bi-8)) % 2) -ne 0){continue}
  "   {0,7:N1} {1,4:N1} {2,7:N1} {3,5} {4,6:N1} {5,5} {6,5} {7,6:N2} {8,7:N1} {9,6:N1} {10,7:N2}" -f ($d.t[$k]/1000),$d.v_mps[$k],$d.az_out[$k],$d.az_src[$k],$d.psi_deg[$k],$d.att_q[$k],$d.fixQ[$k],$d.uni_hdgsd[$k],$d.travel[$k],$d.baseline_dev_pct[$k],$d.cr_resid[$k] }
# --- 16-11: wann ist die Lage weit von der Position weg?
$e = Read-HrLog (Get-ChildItem -Path $Root -File -Filter "2026-10-26 16-11*").FullName
$bad=0; $tot=0
for ($i=0;$i -lt $e.n;$i++){ if($e.v_mps[$i] -lt 1 -or $e.travel[$i] -eq 0 -or $e.fixQ[$i] -lt 4){continue}; $tot++; if([math]::Abs((Wrap180 ($e.travel[$i]-($e.uni_hdg[$i]+88)))) -gt 15){$bad++} }
"16-11: Lage >15 Grad neben der Position in {0} von {1} Frames ({2:N0}%) bei fixQ=4" -f $bad,$tot,(100.0*$bad/[Math]::Max(1,$tot))
$c1=0
for ($k=0;$k -lt $e.n -and $c1 -lt 5;$k++){ if($e.v_mps[$k] -lt 1 -or $e.travel[$k] -eq 0){continue}; $dv=[math]::Abs((Wrap180 ($e.travel[$k]-($e.uni_hdg[$k]+88)))); if($dv -gt 40){ "   t={0,7:N1} v={1,4:N1} travel={2,6:N1} uni_hdg={3,6:N1} psi={4,6:N1} az_out={5,6:N1} f2f={6,6:N1} src={7} att_q={8} hdgsd={9,5:N2}" -f ($e.t[$k]/1000),$e.v_mps[$k],$e.travel[$k],$e.uni_hdg[$k],$e.psi_deg[$k],$e.az_out[$k],$e.f2f_deg[$k],$e.az_src[$k],$e.att_q[$k],$e.uni_hdgsd[$k]; $c1++ } }
