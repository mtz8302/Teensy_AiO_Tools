param([string]$Pattern = '2026-10-01 20-03*', [double]$Thr = 3.0, [double]$RollThr = 4.0, [double]$MinV = 0.5)
. "$PSScriptRoot\HrLog.ps1"
# Heading / roll spikes of the RAW UM982 attitude (analysis only).
#   spike  : |att[k] - median(att[k-2..k+2])| > Thr  (unwrapped around att[k]; a steady turn is NOT a spike)
#   leak   : how far az_out (what AOG gets) is from the clean (median) attitude in that frame
#   detectors: do qf / uni_hdgsd / uni_len / uni_ptchsd / hdop / roll / sats separate spike frames from clean ones?
function Med5($v) { $s = @($v | Sort-Object); return $s[2] }
$f = Get-ChildItem -File -Filter "$Pattern.txt" | Select-Object -First 1
$d = Read-HrLog $f.FullName
$n = $d.n; $hasUni = ($null -ne $d.uni_hdgsd)
"== $($f.Name)  frames=$n  uni=$hasUni  Thr=$Thr deg"
$dev = New-Object double[] $n; $valid = New-Object bool[] $n; $sp = New-Object bool[] $n
$rdev = New-Object double[] $n; $rsp = New-Object bool[] $n
for ($k = 2; $k -lt $n-2; $k++) {
    $ok = $true
    for ($q = $k-2; $q -le $k+2; $q++) { if ($d.qf[$q] -eq 0 -or $d.qf[$q] -gt 5) { $ok = $false; break } }
    $span = ($d.t[$k+2]-$d.t[$k-2])/1000.0
    if (-not $ok -or $span -lt 0.3 -or $span -gt 0.55 -or $d.v_mps[$k] -lt $MinV) { continue }
    $o = @(); $ro = @()
    for ($q = $k-2; $q -le $k+2; $q++) { $o += (Wrap180 ($d.att_hdg_deg[$q]-$d.att_hdg_deg[$k])); $ro += ($d.roll_deg[$q]-$d.roll_deg[$k]) }
    $dev[$k] = -1.0 * (Med5 $o)      # att[k] - median
    $rdev[$k] = -1.0 * (Med5 $ro)
    $valid[$k] = $true
    $sp[$k] = ([math]::Abs($dev[$k]) -gt $Thr)
    $rsp[$k] = ([math]::Abs($rdev[$k]) -gt $RollThr)
}
$nv = @($valid | Where-Object { $_ }).Count; $ns = 0; $nr = 0; $both = 0
for ($k=0;$k -lt $n;$k++){ if($sp[$k]){$ns++}; if($rsp[$k]){$nr++}; if($sp[$k] -and $rsp[$k]){$both++} }
"valid frames $nv ; heading spikes $ns ($([math]::Round(1000.0*$ns/[math]::Max(1,$nv),1)) per 1000) ; roll spikes (>$RollThr) $nr ; both in same frame $both"
$runs = New-Object System.Collections.Generic.List[int]; $cur = 0
for ($k=0;$k -lt $n;$k++){ if($sp[$k]){$cur++} else { if($cur -gt 0){$runs.Add($cur)}; $cur=0 } }
if ($cur -gt 0) { $runs.Add($cur) }
"heading spike runs: $($runs.Count) ; length 1: $(@($runs|?{$_ -eq 1}).Count) ; 2-3: $(@($runs|?{$_ -ge 2 -and $_ -le 3}).Count) ; >3: $(@($runs|?{$_ -gt 3}).Count)"
$ad = @(); for ($k=0;$k -lt $n;$k++){ if($sp[$k]){ $ad += [math]::Abs($dev[$k]) } }
"spike size |att - median| deg: " + ((Stat $ad | ForEach-Object { "p50 $([math]::Round($_.p50,1)) p90 $([math]::Round($_.p90,1)) max $([math]::Round($_.max,1))" }))
# leak to AOG
$lk = @(); $lkAll = @()
for ($k=0;$k -lt $n;$k++){ if(-not $valid[$k]){continue}; $clean = $d.att_hdg_deg[$k] - $dev[$k]; $l = [math]::Abs((Wrap180 ($d.az_out[$k]-$clean))); $lkAll += $l; if($sp[$k]){ $lk += $l } }
"az_out minus clean attitude, SPIKE frames: " + ((Stat $lk | ForEach-Object { "n $($_.n) p50 $([math]::Round($_.p50,1)) p90 $([math]::Round($_.p90,1)) max $([math]::Round($_.max,1)) ; >2deg: $(@($lk|?{$_ -gt 2}).Count) >5deg: $(@($lk|?{$_ -gt 5}).Count)" }))
"az_out minus clean attitude, ALL valid   : " + ((Stat $lkAll | ForEach-Object { "p50 $([math]::Round($_.p50,2)) p90 $([math]::Round($_.p90,2)) p99 $([math]::Round($_.p99,1)) max $([math]::Round($_.max,1))" }))
"firmware verdict on spike frames (rej): " + ((0..($n-1) | ?{ $sp[$_] } | %{ $d.str.rej[$_] } | Group-Object | Sort-Object Count -Descending | %{ "$($_.Name):$($_.Count)" }) -join ' ')
"firmware source on spike frames (src) : " + ((0..($n-1) | ?{ $sp[$_] } | %{ $d.str.src[$_] } | Group-Object | Sort-Object Count -Descending | %{ "$($_.Name):$($_.Count)" }) -join ' ')
Set-Variable -Name SpikeState -Scope Global -Value @{ d=$d; sp=$sp; rsp=$rsp; valid=$valid; dev=$dev; rdev=$rdev }
