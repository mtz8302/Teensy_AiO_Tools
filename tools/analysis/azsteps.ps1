param([string]$Filter = '2026-10-01*')
. "$PSScriptRoot\HrLog.ps1"
# What AOG actually receives: steps of az_out (heading) and roll_bridge_deg (roll) per ~100 ms frame,
# compared with the steps of the RAW receiver values in the same frame. Plus the re-seed events of the log.
"{0,-50} {1,5} | az_out step >5 / >10 / >30 deg | of those raw att step also >5 | RE-SEEDS | roll_out step >1.5 / >3 deg (raw roll step >3)" -f 'log','fr'
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in $files) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    $n = $d.n; $a5=0;$a10=0;$a30=0;$rawAlso=0;$r15=0;$r3=0;$rr3=0
    for ($k=1;$k -lt $n;$k++) {
        $dt = ($d.t[$k]-$d.t[$k-1])/1000.0; if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        $s = [math]::Abs((Wrap180 ($d.az_out[$k]-$d.az_out[$k-1])))
        if ($s -gt 5) { $a5++; if ([math]::Abs((Wrap180 ($d.att_hdg_deg[$k]-$d.att_hdg_deg[$k-1]))) -gt 5) { $rawAlso++ } }
        if ($s -gt 10) { $a10++ }; if ($s -gt 30) { $a30++ }
        $rs = [math]::Abs($d.roll_bridge_deg[$k]-$d.roll_bridge_deg[$k-1]); if ($rs -gt 1.5) { $r15++ }; if ($rs -gt 3) { $r3++ }
        if ([math]::Abs($d.roll_deg[$k]-$d.roll_deg[$k-1]) -gt 3) { $rr3++ }
    }
    $rs = @($d.events | Where-Object { $_ -match 'RE-SEEDED' }).Count
    "{0,-50} {1,5} | {2,5} {3,5} {4,5}              | {5,5}                    | {6,5}     | {7,5} {8,5} ({9})" -f $f.Name,$n,$a5,$a10,$a30,$rawAlso,$rs,$r15,$r3,$rr3
}
