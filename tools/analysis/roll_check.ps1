param([string]$Filter = '2026-10-02 17-*', [double]$AntennaM = 2.2, [double]$StepThr = 0.5)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# ROLL check. The operator: the steering reacts to jumps of 1...2 deg - and "ebenso auf
# Spruenge in Position oder ROLL". AgOpenGPS turns the roll into a lateral shift with
#     rollCorrectionDistance = sin(roll) * antennaHeight
# so a roll STEP of 1 deg at 2.2 m antenna height is 2.2*sin(1 deg) = 3.8 cm of lateral
# jump inside one 100 ms frame - which is why a "harmless looking" roll step matters.
#
#   roll_deg        = the raw dual-antenna roll
#   roll_bridge_deg = what the bridge PUBLISHES (dual LPF / IMU / held)
#   roll_src        = 1 dual, 2 IMU, 3 held
#   lateral step    = |sin(roll_bridge[k]) - sin(roll_bridge[k-1])| * antennaHeight
# ---------------------------------------------------------------------------------
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    $n = $d.n
    $pb = @(); $pr = @(); $lat = @()
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        $pb += [math]::Abs($d.roll_bridge_deg[$k] - $d.roll_bridge_deg[$k - 1])
        $pr += [math]::Abs($d.roll_deg[$k] - $d.roll_deg[$k - 1])
        $lat += ([math]::Abs([math]::Sin($d.roll_bridge_deg[$k] * 0.017453292519943295) - [math]::Sin($d.roll_bridge_deg[$k - 1] * 0.017453292519943295)) * $AntennaM * 100.0)
    }
    $src = @(); for ($k = 0; $k -lt $n; $k++) { $src += [int]$d.roll_src[$k] }
    ''
    '== {0}   frames {1}   antenna {2:N1} m' -f $f.Name, $n, $AntennaM
    '   roll_src (1 dual/2 IMU/3 held): ' + ((@($src) | Group-Object | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Count)" }) -join '  ')
    '   roll range published : {0:N1} ... {1:N1} deg      raw dual: {2:N1} ... {3:N1} deg' -f `
        ($d.roll_bridge_deg | Measure-Object -Minimum).Minimum, ($d.roll_bridge_deg | Measure-Object -Maximum).Maximum, `
        ($d.roll_deg | Measure-Object -Minimum).Minimum, ($d.roll_deg | Measure-Object -Maximum).Maximum
    '   published roll step : p50 {0:N3} p90 {1:N3} p99 {2:N3} max {3:N3} deg   >{4:N2} in {5} frames' -f `
        (Pct $pb 0.5), (Pct $pb 0.9), (Pct $pb 0.99), (($pb | Measure-Object -Maximum).Maximum), $StepThr, (@($pb | Where-Object { $_ -gt $StepThr }).Count)
    '   raw dual roll step  : p50 {0:N3} p90 {1:N3} p99 {2:N3} max {3:N3} deg' -f (Pct $pr 0.5), (Pct $pr 0.9), (Pct $pr 0.99), (($pr | Measure-Object -Maximum).Maximum)
    '   LATERAL step AOG computes from the published roll: p50 {0:N1} p90 {1:N1} p99 {2:N1} max {3:N1} cm' -f `
        (Pct $lat 0.5), (Pct $lat 0.9), (Pct $lat 0.99), (($lat | Measure-Object -Maximum).Maximum)
    $w = @(); for ($k = 1; $k -lt $n; $k++) { $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0; if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }; $w += ,([pscustomobject]@{ k = $k; v = $d.v_mps[$k]; hq = [int]$d.qf[$k]; fQ = [int]$d.fixQ[$k]; rb = $d.roll_bridge_deg[$k]; rr = $d.roll_deg[$k]; sb = [math]::Abs($d.roll_bridge_deg[$k] - $d.roll_bridge_deg[$k - 1]); sr = [math]::Abs($d.roll_deg[$k] - $d.roll_deg[$k - 1]); src = [int]$d.roll_src[$k]; susp = [int]$d.roll_susp[$k]; rej = $d.str.rej[$k]; s = $d.str.src[$k] }) }
    '   worst 8 published roll steps:'
    '        t      v  hq fQ |  roll_pub  dPub   roll_raw  dRaw  src susp  rej      srcHdg'
    foreach ($r in @($w | Sort-Object { -$_.sb } | Select-Object -First 8)) {
        '{0,8:N1} {1,5:N2} {2,3} {3,2} | {4,8:N2} {5,6:N2} {6,8:N2} {7,6:N2} {8,3} {9,4} {10,-7} {11}' -f `
            ($d.t[$r.k] / 1000.0), $r.v, $r.hq, $r.fQ, $r.rb, $r.sb, $r.rr, $r.sr, $r.src, $r.susp, $r.rej, $r.s
    }
}