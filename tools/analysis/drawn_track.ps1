param([string]$Filter = '*', [double]$MinV = 1.5, [int]$Top = 12)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# THE DRAWN TRACK. Until 2026-10-02 the raw log carried only the receiver's fix, while
# AgOpenGPS draws the PUBLISHED position (the bridge's projection while publim=1,
# otherwise the receiver's own) and transmits it as gnssData.latitudeNMEA. So a kink in the
# drawn track was not reconstructible from ANY log. With pub_lat/pub_lon/nmea_dif it is:
#
#   nmea_dif   |latitudeNMEA - latitude| in m   -> does AOG get what the log shows?
#   drawnStep  published position step per 100 ms tick vs v*0.01 s  -> jumps in the track
#   kink       |bearing(pub_lat/pub_lon, 1 s) - psi|              -> the corner itself
#   vsReceiver |bearing(published) - bearing(receiver fix)|        -> projection vs truth
#
# Only for logs recorded with the 2026-10-02 build (103 columns).
# ---------------------------------------------------------------------------------
function Bearing($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    if (($mN -eq 0) -and ($mE -eq 0)) { return [double]::NaN }
    return (Wrap360 ([math]::Atan2($mE, $mN) * 57.29577951308232))
}
function DistM($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    return [math]::Sqrt($mN * $mN + $mE * $mE)
}
$half = 5
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 30) { continue }
    if ($null -eq $d.pub_lat) { continue }        # logged before W1
    $n = $d.n
    ''
    '== {0}   frames {1}   cols {2}' -f $f.Name, $n, $d.names.Count
    $nd = @($d.nmea_dif | Where-Object { $_ -ge 0 })
    if ($nd.Count -gt 5) {
        '   nmea_dif (what AOG gets vs what the log shows): p50 {0:N3} p90 {1:N3} p99 {2:N3} max {3:N3} m' -f (Pct $nd 0.5), (Pct $nd 0.9), (Pct $nd 0.99), (($nd | Measure-Object -Maximum).Maximum)
    } else { '   nmea_dif: not available (n/a in {0} frames)' -f ($n - $nd.Count) }
    $ds = @(); $kink = @(); $vsRx = @(); $rows = New-Object System.Collections.Generic.List[object]
    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t[$k] - $d.t[$k - 1]) / 1000.0
        if (($dt -lt 0.05) -or ($dt -gt 0.15)) { continue }
        if ($d.pub_lat[$k] -ne 0.0 -and $d.pub_lat[$k - 1] -ne 0.0) {
            $ds += ((DistM $d.pub_lat[$k - 1] $d.pub_lon[$k - 1] $d.pub_lat[$k] $d.pub_lon[$k]) - ($d.v_mps[$k] * $dt))
        }
    }
    for ($k = $half + 1; $k -lt $n - $half - 1; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if (($d.pub_lat[$k] -eq 0.0) -or ($d.pub_lat[$k + $half] -eq 0.0)) { continue }
        $b1 = (Bearing $d.pub_lat[$k - $half] $d.pub_lon[$k - $half] $d.pub_lat[$k] $d.pub_lon[$k])
        $b2 = (Bearing $d.pub_lat[$k] $d.pub_lon[$k] $d.pub_lat[$k + $half] $d.pub_lon[$k + $half])
        if ([double]::IsNaN($b1) -or [double]::IsNaN($b2)) { continue }
        $s1 = [math]::Sin($b1 * 0.017453292519943295) + [math]::Sin($b2 * 0.017453292519943295)
        $c1 = [math]::Cos($b1 * 0.017453292519943295) + [math]::Cos($b2 * 0.017453292519943295)
        $bd = Wrap360 ([math]::Atan2($s1, $c1) * 57.29577951308232)
        $k1 = [math]::Abs((Wrap180 ($bd - $d.psi_deg[$k])))
        $r1 = (Bearing $d.lat[$k - $half] $d.lon[$k - $half] $d.lat[$k] $d.lon[$k])
        $r2 = (Bearing $d.lat[$k] $d.lon[$k] $d.lat[$k + $half] $d.lon[$k + $half])
        $kv = [double]::NaN
        if (-not [double]::IsNaN($r1) -and -not [double]::IsNaN($r2)) {
            $s2 = [math]::Sin($r1 * 0.017453292519943295) + [math]::Sin($r2 * 0.017453292519943295)
            $c2 = [math]::Cos($r1 * 0.017453292519943295) + [math]::Cos($r2 * 0.017453292519943295)
            $kv = [math]::Abs((Wrap180 ($bd - (Wrap360 ([math]::Atan2($s2, $c2) * 57.29577951308232)))))
        }
        $kink += $k1; $vsRx += $kv
        $rows.Add([pscustomobject]@{ t = ($d.t[$k] / 1000.0); v = $d.v_mps[$k]; hq = [int]$d.qf[$k]; lim = [int]$d.publim[$k]; k = $k1; r = $kv; nd = $d.nmea_dif[$k] })
    }
    if ($ds.Count -gt 5) { '   published step minus v*dt: p50 {0:N3} p90 {1:N3} p99 {2:N3} max {3:N3} m' -f (Pct $ds 0.5), (Pct $ds 0.9), (Pct $ds 0.99), (($ds | Measure-Object -Maximum).Maximum) }
    if ($kink.Count -gt 5) {
        '   |drawn track (1 s) - psi| : p50 {0:N2} p90 {1:N2} p99 {2:N2} max {3:N2} deg   >5 deg in {4:N1} %' -f (Pct $kink 0.5), (Pct $kink 0.9), (Pct $kink 0.99), (($kink | Measure-Object -Maximum).Maximum), (100.0 * @($kink | Where-Object { $_ -gt 5 }).Count / $kink.Count)
        $vr = @($vsRx | Where-Object { -not [double]::IsNaN($_) })
        if ($vr.Count -gt 5) { '   |drawn track - receiver track|: p50 {0:N2} p90 {1:N2} max {2:N2} deg' -f (Pct $vr 0.5), (Pct $vr 0.9), (($vr | Measure-Object -Maximum).Maximum) }
        ''
        '   worst {0} kink frames:' -f $Top
        '        t      v  hq publim |  kink   drawn-vs-receiver  nmea_dif'
        foreach ($r in @($rows | Sort-Object { -$_.k } | Select-Object -First $Top)) {
            '{0,8:N1} {1,5:N2} {2,3} {3,6} | {4,6:N2} {5,16:N2} {6,10:N3}' -f $r.t, $r.v, $r.hq, $r.lim, $r.k, $r.r, $r.nd
        }
    }
}