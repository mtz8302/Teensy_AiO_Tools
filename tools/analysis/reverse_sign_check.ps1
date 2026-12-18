param([string]$Log, [double]$MinV = 0.3, [double]$MinW = 8.0)
. "$PSScriptRoot\HrLog.ps1"
# Does the MODEL yaw rate (yr, deg/s, = v*tan(delta)/L with UNSIGNED v) have the right sign while the
# firmware flag rev=1?  Truth = d(att_hdg)/dt of the dual-antenna baseline over 0.5 s (body frame, never mirrored),
# restricted to clean frames (qf=4) and |wheel| >= MinW. Prints, for rev=0 and rev=1 separately:
#   share of windows where sign(yr) == sign(att rate)   and   regression slope att_rate = a * yr
$d = Read-HrLog (Join-Path (Get-Location) $Log)
$n = $d.n; $step = 5
"== $Log  frames=$n  rev=1 frames: $(@($d.rev | Where-Object { $_ -eq 1 }).Count)"
$acc = @{ 0 = New-Object System.Collections.Generic.List[object]; 1 = New-Object System.Collections.Generic.List[object] }
for ($i = 0; $i + $step -lt $n; $i += 2) {
    $j = $i + $step; $ok = $true; $yrS = 0.0; $rv = 0
    for ($k = $i; $k -le $j; $k++) {
        if ($d.qf[$k] -ne 4 -or $d.v_mps[$k] -lt $MinV -or [math]::Abs($d.wheel_deg[$k]) -lt $MinW) { $ok = $false; break }
        $yrS += $d.yr[$k]; if ($d.rev[$k] -eq 1) { $rv++ }
    }
    if (-not $ok) { continue }
    if ($rv -ne 0 -and $rv -ne ($step+1)) { continue }
    $dt = ($d.t[$j]-$d.t[$i])/1000.0; if ($dt -lt 0.4 -or $dt -gt 0.7) { continue }
    $a = 0.0; for ($k=$i+1; $k -le $j; $k++) { $s = Wrap180 ($d.att_hdg_deg[$k]-$d.att_hdg_deg[$k-1]); if ([math]::Abs($s) -gt 6) { $a = [double]::NaN; break }; $a += $s }
    if ([double]::IsNaN($a)) { continue }
    $acc[[int]($rv -gt 0)].Add([pscustomobject]@{ att=$a/$dt; yr=$yrS/($step+1); v=$d.v_mps[$i]; w=$d.wheel_deg[$i] })
}
foreach ($rv in 0,1) {
    $L = $acc[$rv]
    if ($L.Count -lt 5) { "rev=$rv : n=$($L.Count) (too few)"; continue }
    $strong = @($L | Where-Object { [math]::Abs($_.att) -gt 3 -and [math]::Abs($_.yr) -gt 3 })
    $agree = @($strong | Where-Object { [math]::Sign($_.att) -eq [math]::Sign($_.yr) }).Count
    $sxy=0.0;$sxx=0.0; foreach ($r in $strong) { $sxy += $r.att*$r.yr; $sxx += $r.yr*$r.yr }
    $slope = if ($sxx -gt 0) { $sxy/$sxx } else { [double]::NaN }
    "rev={0}: windows={1}  strong(|att|>3,|yr|>3 deg/s)={2}  sign(yr)==sign(att): {3} ({4:N0} %)  slope att/yr = {5:N2}  v p50 {6:N2}" -f $rv,$L.Count,$strong.Count,$agree,$(if($strong.Count){100.0*$agree/$strong.Count}else{0}),$slope,(Pct ($L|%{$_.v}) 0.5)
}
