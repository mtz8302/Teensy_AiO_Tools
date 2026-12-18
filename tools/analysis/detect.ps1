param([string]$Filter = '2026-10-01 20-*', [double]$Thr = 3.0, [double]$Off = 88.6)
. "$PSScriptRoot\HrLog.ps1"
# (A) Which quality field detects a raw-attitude spike (|att - median5| > Thr)?   (UNIHEADINGA logs only)
# (B) Which firmware gate rejects frames whose attitude is GOOD by independent evidence?
#     good = qf=4, v>2, |wrap(att+Off - travel chord 0.5 s)| < 4 deg, no spike, uni_hdgsd < 1.5, |uni_len-0.71| < 0.04
function Med5($v) { $s = @($v | Sort-Object); return $s[2] }
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
$A = @{}; $names = 'qf!=4','hsd>1.5','hsd>3','len+-0.03','len+-0.05','|droll|>3','roll>8','fw rej!=none','any of(hsd>1.5,len+-0.03,qf!=4)'
foreach ($nm in $names) { $A[$nm] = @(0,0) }   # spike flagged, clean flagged
$nSp = 0; $nCl = 0; $good = 0; $goodRej = @{}; $m = 111320.0
foreach ($f in $files) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d.uni_hdgsd) { continue }
    $n = $d.n
    for ($k = 5; $k -lt $n-2; $k++) {
        $ok = $true; for ($q=$k-2;$q -le $k+2;$q++){ if($d.qf[$q] -eq 0 -or $d.qf[$q] -gt 5){$ok=$false;break} }
        $span = ($d.t[$k+2]-$d.t[$k-2])/1000.0
        if (-not $ok -or $span -lt 0.3 -or $span -gt 0.55 -or $d.v_mps[$k] -lt 0.5 -or $d.uni_len[$k] -le 0) { continue }
        $o=@(); for($q=$k-2;$q -le $k+2;$q++){ $o += (Wrap180 ($d.att_hdg_deg[$q]-$d.att_hdg_deg[$k])) }
        $sp = ([math]::Abs((Med5 $o)) -gt $Thr)
        $fl = @{
          'qf!=4' = ($d.qf[$k] -ne 4); 'hsd>1.5' = ($d.uni_hdgsd[$k] -gt 1.5); 'hsd>3' = ($d.uni_hdgsd[$k] -gt 3)
          'len+-0.03' = ([math]::Abs($d.uni_len[$k]-0.71) -gt 0.03); 'len+-0.05' = ([math]::Abs($d.uni_len[$k]-0.71) -gt 0.05)
          '|droll|>3' = ([math]::Abs($d.roll_deg[$k]-$d.roll_deg[$k-1]) -gt 3); 'roll>8' = ([math]::Abs($d.roll_deg[$k]) -gt 8)
          'fw rej!=none' = ($d.str.rej[$k] -ne 'none')
        }
        $fl['any of(hsd>1.5,len+-0.03,qf!=4)'] = ($fl['qf!=4'] -or $fl['hsd>1.5'] -or $fl['len+-0.03'])
        if ($sp) { $nSp++ } else { $nCl++ }
        foreach ($nm in $names) { if ($fl[$nm]) { if ($sp) { $A[$nm][0]++ } else { $A[$nm][1]++ } } }
        # (B)
        if ($d.qf[$k] -eq 4 -and $d.v_mps[$k] -gt 2 -and -not $sp -and $d.uni_hdgsd[$k] -lt 1.5 -and [math]::Abs($d.uni_len[$k]-0.71) -lt 0.04 -and $k -ge 6) {
            $i=$k-5; $cl=[math]::Cos($d.lat[$k]*[math]::PI/180)
            $dn=($d.lat[$k]-$d.lat[$i])*$m; $de=($d.lon[$k]-$d.lon[$i])*$m*$cl
            if ([math]::Sqrt($dn*$dn+$de*$de) -gt 0.8 -and $d.fixQ[$k] -eq 4) {
                $tr = Wrap360 ([math]::Atan2($de,$dn)*180/[math]::PI)
                if ([math]::Abs((Wrap180 ($tr - ($d.att_hdg_deg[$k]+$Off)))) -lt 4) {
                    $good++; $r = $d.str.rej[$k]; if (-not $goodRej.ContainsKey($r)) { $goodRej[$r] = 0 }; $goodRej[$r]++
                }
            }
        }
    }
}
"(A) spike frames: $nSp ; clean frames: $nCl   (UM982 attitude spike = |att - median5| > $Thr deg)"
foreach ($nm in $names) { "{0,-36} detects {1,3}/{2} spikes ({3,5:N1} %)   false alarms {4,5}/{5} ({6,4:N1} %)" -f $nm,$A[$nm][0],$nSp,(100.0*$A[$nm][0]/[math]::Max(1,$nSp)),$A[$nm][1],$nCl,(100.0*$A[$nm][1]/[math]::Max(1,$nCl)) }
"(B) frames with independently GOOD attitude: $good ; firmware verdict:"
foreach ($k in ($goodRej.Keys | Sort-Object { -$goodRej[$_] })) { "   {0,-10} {1,5} ({2,5:N1} %)" -f $k,$goodRej[$k],(100.0*$goodRej[$k]/[math]::Max(1,$good)) }
