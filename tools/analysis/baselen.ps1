param([string]$Filter = '2026-10-0*')
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# WHAT IS THE REAL ANTENNA SPACING?  (consensus over every usable log)
# ---------------------------------------------------------------------------------
# Only fixQuality = 4 frames are used: those are the RTK-fixed epochs where the receiver
# actually solves the dual-antenna baseline. Frames with with fixQ 1-3 carry a length
# that is meaningless (p50 1.5 - 4.1 m, measured), so they must not enter the estimate.
#
# Reported per log:  baseline_m  = what HeadingBridge got (Config::physicalBaselineM = 0,
#                                so this is the LEARNED-and-accepted length)
#                    uni_len     = the receiver's OWN length field ($UNIHEADINGA)
# Aggregate:         the median of medians, and a pooled median over all frames.
#
# The EEPROM default should be the pooled median rounded to 1 cm, and the tolerance is
# chosen in percent of it, so an error of one centimetre is irrelevant.
# =================================================================================
$PHYS = 0.72
$pool = New-Object System.Collections.Generic.List[double]
$poolU = New-Object System.Collections.Generic.List[double]
$meds = @()
$medsU = @()

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null
    try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 50 -or $null -eq $d.baseline_m) { continue }
    $bm = New-Object System.Collections.Generic.List[double]
    $ul = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $d.n; $k++) {
        if ($d.fixQ[$k] -ne 4) { continue }
        $x = $d.baseline_m[$k]
        if (-not [double]::IsNaN($x) -and $x -gt 0.01) { $bm.Add($x); $pool.Add($x) }
        if ($null -ne $d.uni_len) {
            $y = $d.uni_len[$k]
            if (-not [double]::IsNaN($y) -and $y -gt 0.01) { $ul.Add($y); $poolU.Add($y) }
        }
    }
    if ($bm.Count -lt 20) { Write-Host ("[skip] {0} - only {1} fixQ=4 length frames" -f $f.Name, $bm.Count); continue }
    $p50 = Pct $bm 0.5; $meds += $p50
    $pu = [double]::NaN; if ($ul.Count -ge 20) { $pu = Pct $ul 0.5; $medsU += $pu }
    $puTxt = '   -  '; if (-not [double]::IsNaN($pu)) { $puTxt = '{0:N3}' -f $pu }
    '  {0,-46} n={1,5}  baseline_m p05 {2:N3} p50 {3:N3} p95 {4:N3} | uni_len p50 {5}' -f `
        $f.Name, $bm.Count, (Pct $bm 0.05), $p50, (Pct $bm 0.95), $puTxt
}

''
'================ CONSENSUS ================'
'   logs used:            {0}' -f $meds.Count
'   median of medians:    {0:N4} m   (baseline_m)' -f (Pct $meds 0.5)
'   mean   of medians:    {0:N4} m' -f (($meds | Measure-Object -Average).Average)
'   min / max of medians: {0:N3} / {1:N3} m' -f (($meds | Measure-Object -Minimum).Minimum), (($meds | Measure-Object -Maximum).Maximum)
'   pooled median:        {0:N4} m   over {1} frames' -f (Pct $pool 0.5), $pool.Count
'   pooled mean:          {0:N4} m' -f (($pool | Measure-Object -Average).Average)
if ($medsU.Count -gt 0) {
    '   uni_len median of medians: {0:N4} m   (receiver field)' -f (Pct $medsU 0.5)
    '   uni_len pooled median:     {0:N4} m   over {1} frames' -f (Pct $poolU 0.5), $poolU.Count
}
''
'   WHICH ANCHOR TO STORE?  share of the ' + $pool.Count + ' pooled fixQ=4 frames inside +-5 %:'
foreach ($a in @(0.700, 0.705, 0.710, 0.711, 0.715, 0.720)) {
    $in = 0; $inLo = 0; $inHi = 0
    foreach ($x in $pool) {
        $dev = 100.0 * ($x - $a) / $a
        if ([math]::Abs($dev) -le 5.0) { $in++ }
        if ($dev -lt -5.0) { $inLo++ }
        if ($dev -gt 5.0) { $inHi++ }
    }
    '     anchor {0:N3} m -> accepted {1,6:N1} %   rejected low {2,5:N1} %   rejected high {3,5:N1} %' -f `
        $a, (100.0 * $in / $pool.Count), (100.0 * $inLo / $pool.Count), (100.0 * $inHi / $pool.Count)
}
''
'   -> EEPROM default (pooled median, 1 cm): {0:N2} m' -f ([math]::Round((Pct $pool 0.5), 2))
''
'   histogram of baseline_m (fixQ=4, pooled), 5 mm bins:'
$byBin = @{}
foreach ($x in $pool) { $b = [math]::Round($x * 200) / 200; if ($byBin.ContainsKey($b)) { $byBin[$b]++ } else { $byBin[$b] = 1 } }
$mx = ($byBin.Values | Measure-Object -Maximum).Maximum
foreach ($b in ($byBin.Keys | Sort-Object)) {
    if ($byBin[$b] -lt 3) { continue }
    $bar = '#' * [math]::Max(1, [int](40.0 * $byBin[$b] / $mx))
    '   {0:N3} m {1,6} {2}' -f $b, $byBin[$b], $bar
}
