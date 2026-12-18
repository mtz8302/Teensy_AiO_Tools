param([string]$Filter = '2026-10-0*', [double]$Thr = 3.0, [double]$MinV = 0.5)
. "$PSScriptRoot\HrLog.ps1"
# Does the RECEIVER's own UNIHEADINGA quality separate the ATTITUDE SPIKES from the clean
# frames? Same spike definition as spikes.ps1 (|att - median5| > Thr; a steady turn is NOT
# a spike, because the median of the 5-frame window follows it). Analysis only - no
# firmware involved. Purpose: choose Config::uniHdgSdGoodDeg / baselineTolPct from data
# instead of guessing them, and check the exact predicate that
# HeadingBridge::attitudeQualityNow() evaluates (the "combined" gate below).
#
#   .\uni_quality.ps1 -Filter '2026-10-02*'
#   .\uni_quality.ps1 -Filter '2026-10-0*' -Thr 3.0
#
# Output per log: which columns exist, spike count, then the detection/false-alarm table.
function Med5($v) { $s = @($v | Sort-Object); return $s[2] }
function Rate($num, $den) { if ($den -le 0) { return 'n/a' }; return '{0,5:N1}%' -f (100.0 * $num / $den) }

$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
if ($files.Count -eq 0) { Write-Host "no log matches '$Filter.txt'"; return }

$totSp = 0; $totCl = 0
$combHit = 0; $combAlarm = 0
$sdSweep = @{}
foreach ($t in @(0.5, 0.75, 1.0, 1.5, 2.0, 3.0)) { $sdSweep[$t] = @(0, 0) }   # hit, alarm
$baseHit = 0; $baseAlarm = 0; $qfHit = 0; $qfAlarm = 0

foreach ($f in $files) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    $n = $d.n
    $hasUni = ($null -ne $d.uni_hdgsd)
    $hasBase = ($null -ne $d.baseline_dev_pct)
    $uniPresent = $hasUni -and ((@($d.uni_hdgsd | Where-Object { $_ -ne 0 }).Count) -gt 0)

    $valid = New-Object bool[] $n; $sp = New-Object bool[] $n; $dev = New-Object double[] $n
    for ($k = 2; $k -lt $n - 2; $k++) {
        $ok = $true
        for ($q = $k - 2; $q -le $k + 2; $q++) { if ($d.qf[$q] -eq 0 -or $d.qf[$q] -gt 5) { $ok = $false; break } }
        $span = ($d.t[$k + 2] - $d.t[$k - 2]) / 1000.0
        if (-not $ok -or $span -lt 0.3 -or $span -gt 0.55 -or $d.v_mps[$k] -lt $MinV) { continue }
        $o = @(); for ($q = $k - 2; $q -le $k + 2; $q++) { $o += (Wrap180 ($d.att_hdg_deg[$q] - $d.att_hdg_deg[$k])) }
        $dev[$k] = -1.0 * (Med5 $o)
        $valid[$k] = $true
        $sp[$k] = ([math]::Abs($dev[$k]) -gt $Thr)
    }
    $nv = @($valid | Where-Object { $_ }).Count
    $ns = 0; for ($k = 0; $k -lt $n; $k++) { if ($sp[$k]) { $ns++ } }
    $nc = $nv - $ns
    $lenMed = ''; if ($hasUni) { $lenMed = 'uni_len p50 {0:N3} m' -f (Pct @($d.uni_len | Where-Object { $_ -gt 0 }) 0.5) }
    $sdMed = ''; if ($hasUni) { $sdMed = 'uni_hdgsd p50 {0:N2} p90 {1:N2} max {2:N2} deg' -f (Pct @($d.uni_hdgsd | Where-Object { $_ -gt 0 }) 0.5), (Pct @($d.uni_hdgsd | Where-Object { $_ -gt 0 }) 0.9), (@($d.uni_hdgsd | Where-Object { $_ -gt 0 }) | Measure-Object -Maximum).Maximum }
    "== {0}  frames {1}  valid {2}  spikes {3}  uniPresent {4}" -f $f.Name, $n, $nv, $ns, $uniPresent
    "   {0}   {1}" -f $lenMed, $sdMed

    if ($nv -lt 10) { continue }
    $totSp += $ns; $totCl += $nc

    for ($k = 0; $k -lt $n; $k++) {
        if (-not $valid[$k]) { continue }
        $isSpk = $sp[$k]
        # (a) qf alone
        if ($d.qf[$k] -ne 4) { if ($isSpk) { $qfHit++ } else { $qfAlarm++ } }
        # (b) uni_hdgsd thresholds: 0/absent counts as "no statement" -> NOT a detector hit
        if ($uniPresent) {
            $sd = $d.uni_hdgsd[$k]
            foreach ($t in @(0.5, 0.75, 1.0, 1.5, 2.0, 3.0)) {
                if (($sd -le 0) -or ($sd -gt $t)) {
                    if ($isSpk) { $sdSweep[$t][0]++ } else { $sdSweep[$t][1]++ }
                }
            }
        }
        # (c) baseline deviation
        if ($hasBase -and $d.baseline_m[$k] -gt 0.01 -and (Pct $d.baseline_m 0.5) -gt 0.01) {
            if ([math]::Abs($d.baseline_dev_pct[$k]) -gt 5.0) { if ($isSpk) { $baseHit++ } else { $baseAlarm++ } }
        }
        # (d) the COMBINED gate = what attitudeQualityNow() evaluates (plus the baseline part)
        $deg = ($d.qf[$k] -ne 4)
        if ($uniPresent) { if (($d.uni_hdgsd[$k] -le 0) -or ($d.uni_hdgsd[$k] -gt 1.0)) { $deg = $true } }
        if ($hasBase -and ($d.baseline_m[$k] -gt 0.01) -and ([math]::Abs($d.baseline_dev_pct[$k]) -gt 5.0)) { $deg = $true }
        if ($deg) { if ($isSpk) { $combHit++ } else { $combAlarm++ } }
    }
}

""
"---- summed over all logs: spikes $totSp, clean $totCl ----"
"detector                 detection        false alarm"
"qf != 4                  {0}       {1}" -f (Rate $qfHit $totSp), (Rate $qfAlarm $totCl)
"baseline dev > 5 %       {0}       {1}" -f (Rate $baseHit $totSp), (Rate $baseAlarm $totCl)
"combined gate            {0}       {1}" -f (Rate $combHit $totSp), (Rate $combAlarm $totCl)
""
"uni_hdgsd threshold sweep (0/unavailable counts as degraded):"
"  thr      detection        false alarm     <- candidate Config::uniHdgSdGoodDeg"
foreach ($t in @(0.5, 0.75, 1.0, 1.5, 2.0, 3.0)) {
    "  {0,4:N2}   {1}       {2}" -f $t, (Rate $sdSweep[$t][0] $totSp), (Rate $sdSweep[$t][1] $totCl)
}
""
"Reading: a good threshold has a HIGH detection AND a LOW false alarm. The cost of a high"
"false alarm is not a wrong heading - it only means the output is rate-limited instead of"
"snapped on that frame, i.e. a little extra smoothing while the turn still passes."