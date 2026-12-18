param([string]$Pattern = '2026-10-01 17-33*', [double]$Offset = 90.0, [double]$MinV = 0.25, [double]$MinChordM = 0.25,
      [double]$MergeGapS = 1.5, [double]$MinSegS = 1.0)
. "$PSScriptRoot\HrLog.ps1"
# K-turn analysis (analysis only). The reversal TRUTH is derived from raw data, independent of the firmware flag:
#   travel = direction of the position chord over 0.5 s (needs >= MinChordM of travel)
#   body   = att_hdg + Offset (dual antenna, never mirrored)
#   truthRev = |wrap(travel - body)| > 120 deg
# Per reversal segment: flag lag/coverage, sign agreement of the model yaw rate yr with the measured attitude
# rate, regression att_rate = a*yr, and the error |psi_att| = |psi - dual body heading| inside/after the segment.
$f = Get-ChildItem -File -Filter "$Pattern.txt" | Select-Object -First 1
$d = Read-HrLog $f.FullName
$n = $d.n
"== $($f.Name)  frames=$n  dur=$([math]::Round(($d.t[$n-1]-$d.t[0])/1000)) s  cols=$($d.names.Count)"
$m = 111320.0
$truth = New-Object int[] $n
for ($k = 0; $k -lt $n; $k++) { $truth[$k] = -1 }
$w = 5
for ($k = $w; $k -lt $n; $k++) {
    $i = $k - $w
    if ($d.qf[$k] -ne 4 -or $d.qf[$i] -ne 4 -or $d.fixQ[$k] -lt 4) { continue }
    if ($d.v_mps[$k] -lt $MinV) { continue }
    $cl = [math]::Cos($d.lat[$k]*[math]::PI/180)
    $dn = ($d.lat[$k]-$d.lat[$i])*$m; $de = ($d.lon[$k]-$d.lon[$i])*$m*$cl
    if ([math]::Sqrt($dn*$dn+$de*$de) -lt $MinChordM) { continue }
    $trav = Wrap360 ([math]::Atan2($de,$dn)*180/[math]::PI)
    $body = Wrap360 ($d.att_hdg_deg[$k] + $Offset)
    $dev = [math]::Abs((Wrap180 ($trav-$body)))
    $truth[$k] = if ($dev -gt 120) { 1 } else { 0 }
}
$known = @($truth | Where-Object { $_ -ge 0 }).Count
"frames with known direction: $known ; truth reverse: $(@($truth | Where-Object { $_ -eq 1 }).Count) ; firmware rev=1: $(@($d.rev | Where-Object { $_ -eq 1 }).Count)"
$tp=0;$fp=0;$fn=0;$tn=0
for ($k=0;$k -lt $n;$k++){ if($truth[$k] -lt 0){continue}; $r=[int]($d.rev[$k] -eq 1); if($truth[$k] -eq 1){ if($r){$tp++}else{$fn++} } else { if($r){$fp++}else{$tn++} } }
"flag vs truth: both reverse=$tp  FALSE reverse (flag only)=$fp  MISSED reverse (truth only)=$fn  both forward=$tn"
$segs = New-Object System.Collections.Generic.List[object]
$s0 = -1; $last = -1
for ($k=0;$k -lt $n;$k++) {
    if ($truth[$k] -eq 1) {
        if ($s0 -lt 0) { $s0 = $k } elseif (($d.t[$k]-$d.t[$last])/1000.0 -gt $MergeGapS) { $segs.Add(@($s0,$last)); $s0 = $k }
        $last = $k
    }
}
if ($s0 -ge 0) { $segs.Add(@($s0,$last)) }
$segs = @($segs | Where-Object { ($d.t[$_[1]]-$d.t[$_[0]])/1000.0 -ge $MinSegS })
"true reversal segments (>= $MinSegS s): $($segs.Count)"

$si = 0
foreach ($sg in $segs) {
    $si++; $a=$sg[0]; $b=$sg[1]; $ts=$d.t[$a]/1000.0; $te=$d.t[$b]/1000.0
    $setK=-1; for($k=[math]::Max(0,$a-30);$k -le $b;$k++){ if($d.rev[$k] -eq 1){ $setK=$k; break } }
    $cov=0; for($k=$a;$k -le $b;$k++){ if($d.rev[$k] -eq 1){$cov++} }
    $clrK=-1; for($k=$b;$k -lt [math]::Min($n,$b+120);$k++){ if($d.rev[$k] -eq 0){ $clrK=$k; break } }
    $lagSet = if($setK -ge 0){ [math]::Round(($d.t[$setK]-$d.t[$a])/1000.0,1) } else { 'never' }
    $lagClr = if($clrK -ge 0){ [math]::Round(($d.t[$clrK]-$d.t[$b])/1000.0,1) } else { '>12' }
    $ag=0;$st=0;$sxy=0.0;$sxx=0.0;$vs=New-Object System.Collections.Generic.List[double];$ws=New-Object System.Collections.Generic.List[double]
    for($k=$a+3;$k -le $b;$k++){
        if($d.qf[$k] -ne 4 -or $d.qf[$k-3] -ne 4){continue}
        $dt=($d.t[$k]-$d.t[$k-3])/1000.0; if($dt -lt 0.2 -or $dt -gt 0.4){continue}
        $ar=0.0; $bad=$false
        for($q=$k-2;$q -le $k;$q++){ $s=Wrap180 ($d.att_hdg_deg[$q]-$d.att_hdg_deg[$q-1]); if([math]::Abs($s) -gt 6){$bad=$true;break}; $ar+=$s }
        if($bad){continue}
        $ar/=$dt; $yr=$d.yr[$k]
        $vs.Add($d.v_mps[$k]); $ws.Add($d.wheel_deg[$k])
        if([math]::Abs($ar) -gt 3 -and [math]::Abs($yr) -gt 3){ $st++; if([math]::Sign($ar) -eq [math]::Sign($yr)){$ag++}; $sxy+=$ar*$yr; $sxx+=$yr*$yr }
    }
    $slope = if($sxx -gt 0){[math]::Round($sxy/$sxx,2)}else{'n/a'}
    $agr = if($st -gt 0){ "$ag/$st ($([math]::Round(100.0*$ag/$st))%)" } else { 'n/a' }
    $mx=0.0; for($k=$a;$k -le $b;$k++){ $e=[math]::Abs($d.psi_att[$k]); if($e -gt $mx -and $d.qf[$k] -eq 4){$mx=$e} }
    $mxAfter=0.0; $tSettle=-1.0
    for($k=$b;$k -lt [math]::Min($n,$b+100);$k++){ $e=[math]::Abs($d.psi_att[$k]); if($d.qf[$k] -eq 4 -and $e -gt $mxAfter){$mxAfter=$e} }
    for($k=$b;$k -lt $n;$k++){
        if($d.qf[$k] -ne 4){continue}
        $bad2=$false
        for($q=$k;$q -lt [math]::Min($n,$k+30);$q++){ if($d.qf[$q] -eq 4 -and [math]::Abs($d.psi_att[$q]) -ge 5){$bad2=$true;break} }
        if(-not $bad2){ $tSettle=($d.t[$k]-$d.t[$b])/1000.0; break }
    }
    $wmax = if($ws.Count){ [math]::Round((Pct ($ws|%{[math]::Abs($_)}) 0.9),0) } else { 'n/a' }
    $vmed = if($vs.Count){ [math]::Round((Pct $vs 0.5),2) } else { 'n/a' }
    $sett = if($tSettle -ge 0){[math]::Round($tSettle,1)}else{'never'}
    "seg {0}: t={1:N1}-{2:N1}s ({3:N1}s) v p50={4} |wheel|p90={5} | flag set +{6}s clr +{7}s cover {8:N0}% | model sign agree {9} slope att/yr {10} | psi_att max in seg {11:N0} max 10s after {12:N0} settled<5deg +{13}s" -f $si,$ts,$te,($te-$ts),$vmed,$wmax,$lagSet,$lagClr,(100.0*$cov/($b-$a+1)),$agr,$slope,$mx,$mxAfter,$sett
}
$big=0;$bigRev=0;$bigFwd=0;$tot=0
for($k=0;$k -lt $n;$k++){ if($d.qf[$k] -ne 4 -or $d.v_mps[$k] -lt 0.3){continue}; $tot++; if([math]::Abs($d.psi_att[$k]) -gt 20){ $big++; if($d.rev[$k] -eq 1){$bigRev++}; if($truth[$k] -eq 0){$bigFwd++} } }
"frames |psi - attitude| > 20 deg (qf=4, v>0.3): $big / $tot ; of these rev=1: $bigRev ; truth=forward: $bigFwd"
