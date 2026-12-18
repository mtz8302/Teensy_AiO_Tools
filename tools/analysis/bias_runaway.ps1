param([string]$Filter = '2026-10-01*', [double]$L = 2.14)
. "$PSScriptRoot\HrLog.ps1"
# Per log: (1) when does wheel-angle quality wq leave the "unusable" zone, what steer bias (bias_deg) is carried then
#          (2) fake yaw rate caused by that bias: 57.3*v*(tan(wheel+bias)-tan(wheel))/L
#          (3) how far psi gets from the dual attitude (qf=4) in the 10 s after the release
#          (4) how many frames qf=4 & LIVE with |psi-att| > 20 deg, and what the bias/yr was
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in $files) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    $n = $d.n
    if ($null -eq $d.wq) { continue }
    $rel = -1
    for ($k=1;$k -lt $n;$k++){ if($d.wq[$k-1] -lt 40 -and $d.wq[$k] -ge 40){ $rel=$k; break } }
    $maxBias = ($d.bias_deg | ForEach-Object { [math]::Abs($_) } | Measure-Object -Maximum).Maximum
    $biasOk = 0; for($k=0;$k -lt $n;$k++){ if($d.wq[$k] -ge 40 -and [math]::Abs($d.bias_deg[$k]) -gt 2.0 -and $d.v_mps[$k] -gt 1.0){ $biasOk++ } }
    $line = "{0,-52} frames={1,5} max|bias|={2,5:N1} deg  frames wq>=40 & |bias|>2 & v>1: {3,4}" -f $f.Name,$n,$maxBias,$biasOk
    if ($rel -ge 0) {
        $t0 = $d.t[$rel]; $b0 = $d.bias_deg[$rel]; $mxe = 0.0; $mxyr = 0.0
        for($k=$rel;$k -lt $n -and ($d.t[$k]-$t0) -lt 10000;$k++){
            if($d.qf[$k] -eq 4){ $e=[math]::Abs((Wrap180 ($d.psi_deg[$k]-($d.att_hdg_deg[$k]+90)))); if($e -gt $mxe){$mxe=$e} }
            if([math]::Abs($d.yr[$k]) -gt $mxyr){ $mxyr=[math]::Abs($d.yr[$k]) }
        }
        $line += " | wq>=40 at t={0:N0}s bias then {1:N1} deg ; within 10 s: max|psi-att|={2:N0} deg, max|yr|={3:N0} deg/s" -f ($t0/1000.0),$b0,$mxe,$mxyr
    } else { $line += " | wq never crossed 40 upward (starts " + [math]::Round($d.wq[0]) + ")" }
    $line
}
