param([string]$Filter = '2026-10-02 17-*', [double]$Thr = 5.0, [double]$MinV = 1.0, [double]$Lateral = 0.6)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# RAW POSITION OUTLIERS: consecutive receiver positions more than Thr metres apart
# although the machine cannot cover that in 100 ms. If such a fix passes the gates it
# reaches AgOpenGPS as a position jump of kilometres - and the 2026-10-02 17-38 log shows
# a maximum raw step of 5.5 MILLION metres, so the receiver (or its parser) delivers a
# coordinate outlier that the bridge did not reject.
# ---------------------------------------------------------------------------------
function DistM($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    return [math]::Sqrt($mN * $mN + $mE * $mE)
}
"{0,-46} {1,6} {2,8} {3,12}" -f 'log','frames','outliers','max raw step (m)'
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    $n = $d.n
    $hits = New-Object System.Collections.Generic.List[int]
    $mx = 0.0
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if ($dt -lt 0.05 -or $dt -gt 0.15) { continue }
        if ($d.v_mps[$k] -lt $MinV) { continue }
        $step = (DistM $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k])
        if ($step -gt $mx) { $mx = $step }
        # The machine must cover about v*dt. Anything beyond that plus the lateral
        # allowance is a POSITION JUMP - and a LATERAL jump of 3 m inside one 100 ms
        # frame is invisible in the total distance of the following drive, yet it rotates
        # the one-second track chord by ~30 deg: that is the KINK in AOG's track.
        $exp = $d.v_mps[$k] * $dt
        if ($step -gt ($exp + $Lateral + 0.5)) { $hits.Add($k) }
    }
    "{0,-46} {1,6} {2,8} {3,12:N1}" -f $f.Name, $n, $hits.Count, $mx
    if ($hits.Count -gt 0) {
        '        t      v  hq fQ |      dRx  exp     pub   lat         lon         sats hdop posSig  pfb publim  rej      src'
        foreach ($k in @($hits | Sort-Object { $d.t[$_] })) {
            '{0,8:N1} {1,5:N2} {2,3} {3,2} | {4,10:N1} {5,6:N3} {6,6:N3} {7,11:F7} {8,11:F7} {9,4} {10,4:N1} {11,6:N2} {12,3} {13,6} {14,-7} {15}' -f `
                ($d.t[$k] / 1000.0), $d.v_mps[$k], $d.qf[$k], $d.fixQ[$k], `
                (DistM $d.lat[$k - 1] $d.lon[$k - 1] $d.lat[$k] $d.lon[$k]), `
                ($d.v_mps[$k] * (($d.t[$k] - $d.t[$k - 1]) / 1000.0)), $d.pub_step[$k], $d.lat[$k], $d.lon[$k], `
                $d.sats[$k], $d.hdop[$k], $d.pos_sigma_m[$k], [int]$d.pfb[$k], [int]$d.publim[$k], $d.str.rej[$k], $d.str.src[$k]
        }
        ''
    }
}