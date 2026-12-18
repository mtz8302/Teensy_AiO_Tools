param([string]$Filter = '2026-10-03*', [int]$Top = 10, [switch]$Trace)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# WHY DOES THE BRIDGE REJECT THE DUAL-ANTENNA ATTITUDE?
#
# Two DIFFERENT gates read status.baselineDevPct (= 100*(baselineLengthM-baselineRefM)/baselineRefM):
#   (1) RejectReason::BASELINE_LENGTH  if |devPct| > Config::baselineTolPct   -> the
#       attitude measurement is DISCARDED, the bridge falls back to COG/dead-reckoning
#       (visible as rej=baseLen in the same row). This is the strong one.
#   (2) attitudeQualityNow()           if |devPct| > Config::baselineTolPct (5.0, the SAME
#                                      knob as (1); it was Config::uniBaseTolPct until
#                                      2026-10-03, when the two duplicate fields were merged)
#       -> the epoch is only marked DEGRADED (att_q = 0, snap suppressed, output
#       rate-limited). The attitude is still used.
# Both also need status.baselineRefM > 0.01 (configured physicalBaselineM, or learned).
#
# So "rej=baseLen in every row" means the baseline check itself is firing; this script
# shows WHICH input made it fire and whether the deviation is real geometry or a bad
# reference. It runs in one pass without per-frame Sort-Object so it is fast on the
# 1 MB single-line logs (uni_quality.ps1 needs >30 s on them and times out).
#
#   .\att_gate.ps1 -Filter '2026-10-03*'
#   .\att_gate.ps1 -Filter '2026-10-02 17-4*'
# ---------------------------------------------------------------------------------
function MinMax($v) { $m = $v | Measure-Object -Minimum -Maximum; return @($m.Minimum, $m.Maximum) }

$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
if ($files.Count -eq 0) { Write-Host "no log matches '$Filter.txt'"; return }

foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    $n = $d.n
    ''
    '================ {0}   frames {1}  cols {2}   t {3:N1}...{4:N1} s' -f $f.Name, $n, $d.names.Count, ($d.t[0] / 1000.0), ($d.t[$n - 1] / 1000.0)

    if ($null -ne $d.baseline_m) {
        $bm = @($d.baseline_m | Where-Object { $_ -gt 0.01 })
        $bd = @(); for ($k = 0; $k -lt $n; $k++) { $x = $d.baseline_dev_pct[$k]; if (-not [double]::IsNaN($x)) { $bd += $x } }
        $bad = @($bd | Where-Object { [math]::Abs($_) -gt 5.0 })
        if ($bm.Count -gt 0) {
            $r = MinMax $bm
            '   baseline_m    p50 {0:N3}  min {1:N3}  max {2:N3} m   (n={3}/{4})' -f (Pct $bm 0.5), $r[0], $r[1], $bm.Count, $n
        } else { '   baseline_m    never > 0.01 m -> the gate has NO input (baselineRefM never set)' }
        $r = MinMax $bd
        '   baseline_dev  p50 {0,8:N2} p90 {1,8:N2} p99 {2,8:N2} max {3,8:N2} %  |  |dev|>5%: {4} ({5:N1} %)' -f `
            (Pct $bd 0.5), (Pct $bd 0.9), (Pct $bd 0.99), $r[1], $bad.Count, (100.0 * $bad.Count / [math]::Max(1, $bd.Count))
        # The reference the firmware compared against is not logged, but it is invertible:
        #   devPct = 100*(solved - ref)/ref  ->  ref = solved / (1 + devPct/100)
        # A CONSTANT ref across the whole log = Config::physicalBaselineM was entered by
        # hand; a ref that equals the solved length = it was learned (physicalBaselineM 0).
        $ref = @()
        for ($k = 0; $k -lt $n; $k++) {
            if ($d.baseline_m[$k] -gt 0.01 -and -not [double]::IsNaN($d.baseline_dev_pct[$k])) {
                $rf = $d.baseline_m[$k] / (1.0 + $d.baseline_dev_pct[$k] / 100.0)
                if ($rf -gt 0.01) { $ref += $rf }
            }
        }
        if ($ref.Count -gt 0) {
            $r = MinMax $ref
            '   baselineRefM  p50 {0:N3}  min {1:N3}  max {2:N3} m  <- BACK-CALCULATED (not logged)' -f (Pct $ref 0.5), $r[0], $r[1]
            # TRACE: the only writer of baselineRefM is the learning block
            # (status.baselineLearnCount < Config::baselineLearnFrames, default 100) - after
            # that the reference is frozen for the whole run. If the trace settles at frame
            # ~100 and stays there, a bad first 10 s poisons the gate for the whole drive.
            if ($Trace) {
                '   ref trace (t / solved / dev% / ref):'
                foreach ($k in @(0, 1, 2, 3, 5, 10, 20, 40, 60, 80, 99, 100, 101, 150, 300, ($n - 1))) {
                    if ($k -ge $n -or $d.baseline_m[$k] -le 0.01) { continue }
                    $rf = $d.baseline_m[$k] / (1.0 + $d.baseline_dev_pct[$k] / 100.0)
                    '{0,9:N1} {1,8:N3} {2,9:N2} {3,8:N3}' -f ($d.t[$k] / 1000.0), $d.baseline_m[$k], $d.baseline_dev_pct[$k], $rf
                }
            }
        }
    } else { '   baseline columns absent in this log' }

    if ($null -ne $d.uni_hdgsd) {
        $sd = @($d.uni_hdgsd | Where-Object { $_ -gt 0 })
        $noSol = 0; $gtGood = 0; $gtBad = 0
        for ($k = 0; $k -lt $n; $k++) { $s = $d.uni_hdgsd[$k]; if ($s -le 0) { $noSol++ } elseif ($s -gt 1.0) { $gtGood++ }; if ($s -ge 2.5) { $gtBad++ } }
        $r = MinMax $sd
        '   uni_hdgsd     p50 {0,7:N2} p90 {1,8:N2} max {2,8:N2} deg | <=0: {3} ({4:N1}%)  >1.0: {5} ({6:N1}%)  >=2.5: {7}' -f `
            (Pct $sd 0.5), (Pct $sd 0.9), $r[1], $noSol, (100.0 * $noSol / $n), $gtGood, (100.0 * $gtGood / $n), $gtBad
    }

    $qbad = 0; for ($k = 0; $k -lt $n; $k++) { if ([int]$d.qf[$k] -ne 4) { $qbad++ } }
    '   qf != 4       {0} ({1:N1} %)   fixQ: {2}   sats p50 {3:N0}   hdop p50 {4:N1}' -f $qbad, (100.0 * $qbad / $n), `
        ((@($d.fixQ) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join ' '), (Pct @($d.sats) 0.5), (Pct @($d.hdop) 0.5)

    foreach ($col in @('att_q', 'str.rej', 'str.src', 'out_snap')) {
        $v = $d; foreach ($p in $col.Split('.')) { $v = $v.$p }
        if ($null -ne $v) { '   {0,-12}  {1}' -f $col, ((@($v) | Group-Object | Sort-Object Count -Descending | ForEach-Object { "$($_.Name):$($_.Count)" }) -join '  ') }
    }
}
