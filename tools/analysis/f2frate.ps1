param([string]$Filter = '2026-10-03 16*')
. "$PSScriptRoot\HrLog.ps1"
# HOW OFTEN DOES A FIX-TO-FIX HEADING ACTUALLY ARRIVE?
# ---------------------------------------------------------------------------------
# HeadingBridge treats the fix-to-fix heading as a FORWARD-looking window: it starts a
# reference point and waits until the machine has moved Config::minDisplacementForFixToFixM
# (0.5 m) away from it (HeadingBridge.cpp:2758-2789). So the update rate is
#     v / 0.5   per second   ->  at 0.1 m/s that is ONE heading every 5 s.
# WheelAngleFusion solved exactly this with a 300-entry ring buffer and a LOOK-BACK
# (WheelAngleFusion.h:1038). This tool measures the forward-looking rate in the logs:
# the interval between two frames where f2f_deg actually changed.
$BIN = @(0.1, 0.3, 0.5, 1.0, 2.0, 1.0e9)
$LBL = @('< 0.1', '0.1-0.3', '0.3-0.5', '0.5-1.0', '1.0-2.0', '> 2.0')

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 100) { continue }
    $n = $d.n
    ''; '================ {0}   ({1} frames, {2:N1} s)' -f $f.Name, $n, (($d.t_ms[$n - 1] - $d.t_ms[0]) / 1000.0)
    '   {0,-8} {1,6} {2,11} {3,10} {4,11} {5,9}' -f 'v m/s', 'frames', 'f2f updates', '|psi-f2f|', 'gap p50 s', 'theo gap'
    for ($b = 0; $b -lt $BIN.Count; $b++) {
        $lo = 0.0; if ($b -gt 0) { $lo = $BIN[$b - 1] }
        $hi = $BIN[$b]
        $c = 0; $upd = 0; $prev = [double]::NaN; $prevT = 0
        $gaps = New-Object System.Collections.Generic.List[double]
        $diffs = New-Object System.Collections.Generic.List[double]
        for ($k = 0; $k -lt $n; $k++) {
            $v = $d.v_mps[$k]
            if ($v -lt $lo -or $v -ge $hi) { continue }
            $c++
            $cur = $d.f2f_deg[$k]
            if ([double]::IsNaN($prev) -or [math]::Abs(([double]$cur) - $prev) -gt 1.0e-4) {
                $upd++
                if (-not [double]::IsNaN($prev) -and $prevT -gt 0) { $gaps.Add(($d.t_ms[$k] - $prevT) / 1000.0) }
                $prev = [double]$cur; $prevT = $d.t_ms[$k]
            }
            $diffs.Add([math]::Abs(([double]$d.psi_deg[$k]) - ([double]$cur)) - 0.0)
        }
        if ($c -lt 20) { continue }
        $secs = 0.0
        if ($gaps.Count -gt 3) { for ($g = 0; $g -lt $gaps.Count; $g++) { $secs += $gaps[$g] } }
        $theo = 'n/a'
        if ($lo + $hi -gt 0.0 -and $hi -lt 1.0e8) { $theo = '{0:N1} s' -f (0.5 / (($lo + $hi) / 2.0)) }
        elseif ($hi -ge 1.0e8) { $theo = '{0:N1} s' -f (0.5 / $lo) }
        '   {0,-8} {1,6} {2,11} {3,10:N1} {4,11:N2} {5,9}' -f `
            $LBL[$b], $c, $upd, (Pct $diffs 0.5), (Pct $gaps 0.5), $theo
    }
}
