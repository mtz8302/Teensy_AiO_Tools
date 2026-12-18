param([string]$Log = '2026-10-01 20-21 kreise.txt', [double]$L = 2.14, [double]$WinS = 1.0,
      [double]$MinWheel = 8.0, [double]$MinV = 0.4)
. "$PSScriptRoot\HrLog.ps1"
# Tests the claim "the circle radius at the same wheel angle depends strongly on speed".
# Independent of every filter output: only RAW receiver data is used for the geometry.
#   omega_att  = d(att_hdg)/dt over WinS            (dual-antenna baseline azimuth; the offset cancels)
#   vp         = chord length of the fixes over WinS / WinS   (path speed, NOT the VTG value)
#   kappa      = omega_att / vp                     [1/m]
#   k_geo      = kappa * L / tan(wheel)             1.0 = Ackermann bicycle model fits
#   L_impl     = tan(wheel) / kappa                 [m]  (== wheelbase if the model fits)
# Only windows with qf=4, fixQ=4 and a monotonic heading change (no spikes) are used.
$d = Read-HrLog (Join-Path (Get-Location) $Log)
$n = $d.n
"== $Log   frames=$n  dur=$([math]::Round(($d.t[$n-1]-$d.t[0])/1000)) s  L=$L m"
$rows = New-Object System.Collections.Generic.List[object]
$step = [int][math]::Round($WinS * 10)
for ($i = 0; $i + $step -lt $n; $i += 2) {
    $j = $i + $step
    $dt = ($d.t[$j] - $d.t[$i]) / 1000.0
    if ($dt -lt $WinS*0.8 -or $dt -gt $WinS*1.3) { continue }
    $bad = $false
    for ($k = $i; $k -le $j; $k++) { if ($d.qf[$k] -ne 4 -or $d.fixQ[$k] -ne 4) { $bad = $true; break } }
    if ($bad) { continue }
    # unwrap heading along the window, reject if a single step is a spike (> 6 deg/100 ms)
    $acc = 0.0; $spike = $false
    for ($k = $i+1; $k -le $j; $k++) {
        $s = Wrap180 ($d.att_hdg_deg[$k] - $d.att_hdg_deg[$k-1])
        if ([math]::Abs($s) -gt 6.0) { $spike = $true; break }
        $acc += $s
    }
    if ($spike) { continue }
    $omega = $acc / $dt                                # deg/s, positive = clockwise (compass)
    $m = 111320.0; $cl = [math]::Cos($d.lat[$i] * [math]::PI/180)
    # arc length: sum of consecutive fix steps (robust against the chord shortening in a circle)
    $arc = 0.0
    for ($k = $i+1; $k -le $j; $k++) {
        $dn = ($d.lat[$k]-$d.lat[$k-1])*$m; $de = ($d.lon[$k]-$d.lon[$k-1])*$m*$cl
        $arc += [math]::Sqrt($dn*$dn+$de*$de)
    }
    $vp = $arc / $dt
    if ($vp -lt $MinV) { continue }
    $w = 0.0; for ($k = $i; $k -le $j; $k++) { $w += $d.wheel_deg[$k] }; $w /= ($step+1)
    if ([math]::Abs($w) -lt $MinWheel) { continue }
    $vtg = 0.0; for ($k = $i; $k -le $j; $k++) { $vtg += $d.v_mps[$k] }; $vtg /= ($step+1)
    $kappa = ($omega * [math]::PI/180) / $vp
    $tw = [math]::Tan($w * [math]::PI/180)
    if ([math]::Abs($kappa) -lt 1e-4) { continue }
    $rows.Add([pscustomobject]@{ t=$d.t[$i]/1000.0; w=$w; vp=$vp; vtg=$vtg; omega=$omega; R=1.0/[math]::Abs($kappa);
        kgeo=($kappa*$L/$tw); Limpl=($tw/$kappa); sgn=([math]::Sign($omega) -eq [math]::Sign($w)) })
}
"usable windows: $($rows.Count)"
if ($rows.Count -lt 5) { return }
$ok = @($rows | Where-Object { $_.sgn })
"windows with the heading turning the SAME way as the wheel: $($ok.Count) / $($rows.Count)"
"-- overall k_geo (1.0 = wheel angle and path curvature are consistent): "
Stat ($ok | ForEach-Object { $_.kgeo }) | Format-Table -AutoSize | Out-String -Width 200
"-- vs PATH speed (vp) --"
foreach ($b in @(@(0.4,1.0),@(1.0,1.5),@(1.5,2.0),@(2.0,3.0),@(3.0,10.0))) {
    $sel = @($ok | Where-Object { $_.vp -ge $b[0] -and $_.vp -lt $b[1] })
    if ($sel.Count -lt 3) { continue }
    $s = Stat ($sel | ForEach-Object { $_.kgeo }); $ls = Stat ($sel | ForEach-Object { $_.Limpl }); $ws = Stat ($sel | ForEach-Object { [math]::Abs($_.w) })
    "v {0,3:N1}-{1,4:N1} m/s  n={2,4}  |wheel| p50={3,5:N1}  k_geo p50={4,5:N2} (p10 {5,5:N2} p90 {6,5:N2})  L_impl p50={7,5:N2} m  R p50={8,5:N1} m" -f $b[0],$b[1],$sel.Count,$ws.p50,$s.p50,(Pct ($sel|%{$_.kgeo}) 0.1),$s.p90,$ls.p50,(Pct ($sel|%{$_.R}) 0.5)
}
"-- vs |wheel| (same speed range 0.8-2.0 m/s to remove the speed effect) --"
foreach ($b in @(@(8,14),@(14,20),@(20,26),@(26,34),@(34,50))) {
    $sel = @($ok | Where-Object { [math]::Abs($_.w) -ge $b[0] -and [math]::Abs($_.w) -lt $b[1] -and $_.vp -ge 0.8 -and $_.vp -lt 2.0 })
    if ($sel.Count -lt 3) { continue }
    $s = Stat ($sel | ForEach-Object { $_.kgeo }); $ls = Stat ($sel | ForEach-Object { $_.Limpl })
    "|wheel| {0,2}-{1,2} deg n={2,4}  k_geo p50={3,5:N2}  L_impl p50={4,5:N2} m  R p50={5,5:N1} m" -f $b[0],$b[1],$sel.Count,$s.p50,$ls.p50,(Pct ($sel|%{$_.R}) 0.5)
}
"-- regression omega = a * v * tan(wheel)/L  (through origin; a = k_geo overall) and a vs speed (two bins at same |wheel| 14-30) --"
foreach ($b in @(@(0.4,1.2),@(1.2,2.0),@(2.0,10.0))) {
    $sel = @($ok | Where-Object { $_.vp -ge $b[0] -and $_.vp -lt $b[1] -and [math]::Abs($_.w) -ge 14 -and [math]::Abs($_.w) -lt 30 })
    if ($sel.Count -lt 3) { continue }
    $sxy = 0.0; $sxx = 0.0
    foreach ($r in $sel) { $x = $r.vp * [math]::Tan($r.w*[math]::PI/180)/$L * 180/[math]::PI; $sxy += $x*$r.omega; $sxx += $x*$x }
    "v {0,3:N1}-{1,4:N1}  n={2,4}  a = {3:N3}" -f $b[0],$b[1],$sel.Count,($sxy/$sxx)
}
"-- speed: VTG (v_mps) vs path speed from fixes (vp), ratio p50 / noise --"
$rat = @($ok | ForEach-Object { if ($_.vp -gt 0.3) { $_.vtg / $_.vp } })
Stat $rat | Format-Table -AutoSize | Out-String -Width 200
