param([string]$Filter = '2026-10-01*', [double]$Thr = 20.0)
. "$PSScriptRoot\HrLog.ps1"
# For frames with a GOOD attitude (qf=4, v>1) where psi/az_out is more than Thr deg off the measured body heading:
# was guidance engaged (guid=1)?  Does the aog target angle move while it is wrong?
"{0,-52} {1,5} {2,5} | guid=1 share of ALL qf4 v>1 | guid=1 share of the >{3} deg frames | aog_tgt p90 |deg| in those frames" -f 'log','qf4v1','bad',$Thr
foreach ($f in (Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    $n=$d.n; $tot=0; $g=0; $bad=0; $bg=0; $tg = New-Object System.Collections.Generic.List[double]
    for ($k=0;$k -lt $n;$k++) {
        if ($d.qf[$k] -ne 4 -or $d.v_mps[$k] -lt 1.0) { continue }
        $tot++; if ($d.guid[$k] -eq 1) { $g++ }
        if ([math]::Abs((Wrap180 ($d.az_out[$k]-$d.att_hdg_deg[$k]))) -gt $Thr) { $bad++; if ($d.guid[$k] -eq 1) { $bg++; $tg.Add([math]::Abs($d.aog_tgt_deg[$k])) } }
    }
    $p = if ($tg.Count -gt 3) { [math]::Round((Pct $tg 0.9),1) } else { 'n/a' }
    "{0,-52} {1,5} {2,5} | {3,5:N0} %                     | {4,5:N0} % ({5} frames)                      | {6}" -f $f.Name,$tot,$bad,(100.0*$g/[math]::Max(1,$tot)),(100.0*$bg/[math]::Max(1,$bad)),$bg,$p
}
