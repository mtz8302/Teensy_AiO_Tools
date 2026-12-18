param([string]$Filter = '2026-10-01*')
. "$PSScriptRoot\HrLog.ps1"
# Reference length the baseline gate has learned: ref = baseline_m / (1 + baseline_dev_pct/100), per log.
# Compared with the length UM982 reports on clean frames (UNIHEADINGA, qf=4, hdgsd<1.5) and the gate's verdicts.
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in $files) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    $n = $d.n; $refs = New-Object System.Collections.Generic.List[double]; $bl = 0; $tot = 0; $devs = New-Object System.Collections.Generic.List[double]
    $uni = New-Object System.Collections.Generic.List[double]
    for ($k=0;$k -lt $n;$k++) {
        if ($d.baseline_m[$k] -gt 0.01 -and [math]::Abs($d.baseline_dev_pct[$k]) -gt 0.001 -and $d.qf[$k] -eq 4) {
            $refs.Add($d.baseline_m[$k]/(1.0+$d.baseline_dev_pct[$k]/100.0)); $devs.Add($d.baseline_dev_pct[$k]); $tot++
            if ($d.str.rej[$k] -eq 'baseLen') { $bl++ }
        }
        if ($null -ne $d.uni_hdgsd -and $d.qf[$k] -eq 4 -and $d.uni_hdgsd[$k] -gt 0 -and $d.uni_hdgsd[$k] -lt 1.5 -and $d.uni_len[$k] -gt 0.3) { $uni.Add($d.uni_len[$k]) }
    }
    if ($refs.Count -lt 20) { continue }
    $r = Stat $refs; $dv = Stat $devs
    $u = if ($uni.Count -gt 20) { "UM982 len on clean frames: median {0:N3} m" -f (Pct $uni 0.5) } else { 'no uni' }
    "{0,-52} learned ref median {1:N3} m (p10 {2:N3} p90 {3:N3}) | dev% p50 {4,5:N1} p5 {5,5:N1} | qf4 frames {6,5} rejected baseLen {7,4} | {8}" -f $f.Name,$r.p50,(Pct $refs 0.1),$r.p90,$dv.p50,(Pct $devs 0.05),$tot,$bl,$u
}
