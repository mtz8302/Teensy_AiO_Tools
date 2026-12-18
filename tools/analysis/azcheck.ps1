param([string]$Pattern = '2026-10-01 20-15*', [double]$MinV = 0.5)
. "$PSScriptRoot\HrLog.ps1"
# Sanity check of the reference: az_out (AOG) vs raw attitude (att_hdg_deg) per firmware state/source.
# In pass-through az_out == att (psi = att + 90, az_out = psi - 90).
$f = Get-ChildItem -File -Filter "$Pattern.txt" | Select-Object -First 1
$d = Read-HrLog $f.FullName
$n = $d.n
"== $($f.Name)"
$g = @{}
for ($k=0;$k -lt $n;$k++) {
    if ($d.v_mps[$k] -lt $MinV) { continue }
    $key = "$($d.str.state[$k])/$($d.str.src[$k])/qf$($d.qf[$k])"
    if (-not $g.ContainsKey($key)) { $g[$key] = New-Object System.Collections.Generic.List[double] }
    $g[$key].Add([math]::Abs((Wrap180 ($d.az_out[$k]-$d.att_hdg_deg[$k]))))
}
foreach ($key in ($g.Keys | Sort-Object)) {
    $s = Stat $g[$key]
    if ($s.n -lt 5) { continue }
    "{0,-26} n={1,5}  |az_out-att| p50 {2,6:N1} p90 {3,6:N1} p99 {4,6:N1}" -f $key,$s.n,$s.p50,$s.p90,$s.p99
}
"-- time series around the largest deviations (t, v, qf, att, az_out, psi, cog, src, rej, rev) --"
$idx = 0..($n-1) | Where-Object { $d.v_mps[$_] -ge $MinV -and $d.qf[$_] -eq 4 } | Sort-Object { -[math]::Abs((Wrap180 ($d.az_out[$_]-$d.att_hdg_deg[$_]))) } | Select-Object -First 1
$c = $idx
for ($k=[math]::Max(0,$c-12); $k -le [math]::Min($n-1,$c+12); $k++) {
    "{0,7:N1} v={1,4:N1} qf={2} att={3,6:N1} az_out={4,6:N1} psi-90={5,6:N1} cog={6,6:N1} rev={7} {8}/{9} rej={10} wheel={11,5:N1}" -f ($d.t[$k]/1000.0),$d.v_mps[$k],$d.qf[$k],$d.att_hdg_deg[$k],$d.az_out[$k],(Wrap360 ($d.psi_deg[$k]-90)),$d.cog_deg[$k],$d.rev[$k],$d.str.state[$k],$d.str.src[$k],$d.str.rej[$k],$d.wheel_deg[$k]
}
