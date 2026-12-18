param([string]$Filter = '2026-10-01*', [double]$MinV = 2.0, [double]$MaxTurn = 2.0, [double]$AogOffset = 88.0)
. "$PSScriptRoot\HrLog.ps1"
# Antenna offset from RAW data only: on straight forward driving (path turn rate < MaxTurn deg/s over 1 s, qf=4,
# fixQ=4, v>MinV, |wheel|<5) the position chord direction (0.5 s) = path = body heading + side slip.
#   offset_est = circular mean of wrap(travel - att)   -> the value that must be added to the receiver azimuth
# Reported with the sd, so a 1-2 deg difference between 88 and 90 can be judged against the noise.
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
$all = New-Object System.Collections.Generic.List[double]
foreach ($f in $files) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    $n = $d.n; $m = 111320.0; $vals = New-Object System.Collections.Generic.List[double]
    for ($k=10;$k -lt $n;$k++) {
        $i=$k-5; $j=$k-10
        if ($d.v_mps[$k] -lt $MinV -or [math]::Abs($d.wheel_deg[$k]) -gt 5) { continue }
        $okf=$true; for($q=$j;$q -le $k;$q++){ if($d.qf[$q] -ne 4 -or $d.fixQ[$q] -ne 4){$okf=$false;break} }
        if(-not $okf){continue}
        $cl=[math]::Cos($d.lat[$k]*[math]::PI/180)
        $dn1=($d.lat[$k]-$d.lat[$i])*$m; $de1=($d.lon[$k]-$d.lon[$i])*$m*$cl
        $dn0=($d.lat[$i]-$d.lat[$j])*$m; $de0=($d.lon[$i]-$d.lon[$j])*$m*$cl
        $t1=[math]::Atan2($de1,$dn1)*180/[math]::PI; $t0=[math]::Atan2($de0,$dn0)*180/[math]::PI
        if ([math]::Abs((Wrap180 ($t1-$t0)))*2 -gt $MaxTurn) { continue }
        $tr = Wrap360 $t1
        $o = Wrap180 ($tr - $d.att_hdg_deg[$k])
        # the attitude itself must be calm (no spike): step to the neighbours small
        if ([math]::Abs((Wrap180 ($d.att_hdg_deg[$k]-$d.att_hdg_deg[$k-5]))) -gt 3) { continue }
        $vals.Add($o); $all.Add($o)
    }
    if ($vals.Count -ge 20) {
        $s = Stat $vals
        "{0,-52} n={1,5}  travel - att: median {2,6:N2}  mean {3,6:N2}  sd {4,5:N2}  p10 {5,6:N1} p90 {6,6:N1}" -f $f.Name,$s.n,$s.p50,$s.mean,$s.sd,(Pct $vals 0.1),$s.p90
    }
}
$s = Stat $all
"ALL logs: n=$($s.n)  travel - att median $([math]::Round($s.p50,2))  mean $([math]::Round($s.mean,2))  sd $([math]::Round($s.sd,2))   (AOG offset = $AogOffset, firmware default = 90)"
