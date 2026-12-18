param([string]$Filter = '2026-10-02 17-*', [double]$MinV = 1.5)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# "In der Spur ist in AOG ein KNICK zu sehen" - a corner in the drawn track means the
# PUBLISHED position changed DIRECTION abruptly, not that it jumped in length. The forward
# projection integrates along psi (HeadingBridge::updateProjection: dirSign * psi), while
# the track a user sees comes from the positions. So the corner size is
#
#   kink(k) = |wrap180( trackChord(k) - psi(k) )|      (the projection's own basis)
#   ref(k)  = |wrap180( trackChord(k) - attitude )|    (the truth, never mirrored)
#
# If kink >> ref, psi is the odd one out and the projection draws a corner. Handovers
# (publim 0<->1, i.e. receiver position <-> projection) are where a corner becomes visible,
# so they are counted separately.
# ---------------------------------------------------------------------------------
function Bearing($la1, $lo1, $la2, $lo2) {
    $mN = ($la2 - $la1) * 111320.0
    $mE = ($lo2 - $lo1) * 111320.0 * [math]::Cos($la1 * 0.017453292519943295)
    if (($mN -eq 0) -and ($mE -eq 0)) { return [double]::NaN }
    return (Wrap360 ([math]::Atan2($mE, $mN) * 57.29577951308232))
}
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $half = 5   # +/- 5 frames = 1 s track baseline
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    $n = $d.n
    $ss = 0.0; $cc = 0.0; $m = 0
    for ($k = 0; $k -lt $n; $k++) {
        if ($d.qf[$k] -ne 4 -or $d.az_out[$k] -eq 0.0) { continue }
        $r = (Wrap180 ($d.psi_deg[$k] - $d.az_out[$k])) * 0.017453292519943295
        $ss += [math]::Sin($r); $cc += [math]::Cos($r); $m++
    }
    $off = if ($m -gt 10) { Wrap360 ([math]::Atan2($ss, $cc) * 57.29577951308232) } else { 90.0 }
    $kink = @(); $ref = @(); $kinkTurn = @()
    for ($k = $half + 1; $k -lt $n - $half - 1; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        # bearing over a ONE SECOND baseline (two chords, circular mean). A two-frame
        # chord is 0.3 m at 1.5 m/s, where the RTK noise alone swings the bearing by
        # ~8 deg and can even flip it - that produced 140...160 deg "outliers" which are
        # measurement noise, not track corners. One second is 1.5 m at 1.5 m/s and
        # 8 m at 8 m/s, i.e. the bearing noise drops below 1 deg.
        $s1 = 0.0; $c1 = 0.0; $okc = 0
        $kA = $k - $half; $kB = $k + $half
        $aA = (Bearing $d.lat[$kA] $d.lon[$kA] $d.lat[$k] $d.lon[$k])
        $aB = (Bearing $d.lat[$k] $d.lon[$k] $d.lat[$kB] $d.lon[$kB])
        foreach ($a1 in @($aA, $aB)) {
            if ([double]::IsNaN($a1)) { continue }
            $r = $a1 * 0.017453292519943295; $s1 += [math]::Sin($r); $c1 += [math]::Cos($r); $okc++
        }
        if ($okc -lt 2) { continue }
        $ch = Wrap360 ([math]::Atan2($s1, $c1) * 57.29577951308232)
        $a = [math]::Abs((Wrap180 ($ch - $d.psi_deg[$k])))
        $attB = Wrap360 ($d.att_hdg_deg[$k] + $off)
        $b = [math]::Abs((Wrap180 ($ch - $attB)))
        $kink += $a; $ref += $b
        if ([math]::Abs($d.wheel_deg[$k]) -gt 5.0) { $kinkTurn += $a }
    }
    $sw = 0; for ($k = 1; $k -lt $n; $k++) { if ([int]$d.publim[$k] -ne [int]$d.publim[$k - 1]) { $sw++ } }
    ''
    '== {0}   frames {1}   offset {2:N2}   publim handovers {3}' -f $f.Name, $n, $off, $sw
    if ($kink.Count -lt 5) { '   not enough frames above {0:N1} m/s' -f $MinV; continue }
    '   frames used {0} (v > {1:N1} m/s)' -f $kink.Count, $MinV
    '   |track - psi|      p50 {0:N2}  p90 {1:N2}  p99 {2:N2}  max {3:N2} deg   >5 deg in {4:N1} %' -f `
        (Pct $kink 0.5), (Pct $kink 0.9), (Pct $kink 0.99), (($kink | Measure-Object -Maximum).Maximum), (100.0 * @($kink | Where-Object { $_ -gt 5 }).Count / $kink.Count)
    '   |track - attitude| p50 {0:N2}  p90 {1:N2}  p99 {2:N2}  max {3:N2} deg   >5 deg in {4:N1} %' -f `
        (Pct $ref 0.5), (Pct $ref 0.9), (Pct $ref 0.99), (($ref | Measure-Object -Maximum).Maximum), (100.0 * @($ref | Where-Object { $_ -gt 5 }).Count / $ref.Count)
    if ($kinkTurn.Count -gt 3) { '   in turns only: |track - psi| p50 {0:N2} p90 {1:N2} max {2:N2} deg' -f (Pct $kinkTurn 0.5), (Pct $kinkTurn 0.9), (($kinkTurn | Measure-Object -Maximum).Maximum) }
    # --- the projection's OWN residuals (logged) ------------------------------
    $ctk = @(); $rng = @(); $al = @(); $rd = @()
    for ($k = 1; $k -lt $n - 1; $k++) {
        if ($d.v_mps[$k] -lt $MinV) { continue }
        if ([int]$d.publim[$k] -ne 1) { continue }      # only where the PROJECTION is published
        $ctk += $d.proj_ctk_m[$k]; $rng += $d.proj_rng_m[$k]; $al += $d.proj_along_m[$k]; $rd += [math]::Abs($d.proj_r_deg[$k])
    }
    if ($ctk.Count -gt 5) {
        '   WHILE THE PROJECTION IS PUBLISHED (n={0} frames):' -f $ctk.Count
        '     cross-track |proj_ctk| p50 {0:N2} p90 {1:N2} max {2:N2} m   (this IS the drawn track offset from the fix)' -f (Pct $ctk 0.5), (Pct $ctk 0.9), (($ctk | Measure-Object -Maximum).Maximum)
        '     along      |proj_along| p50 {0:N2} p90 {1:N2} max {2:N2} m' -f (Pct $al 0.5), (Pct $al 0.9), (($al | Measure-Object -Maximum).Maximum)
        '     radial     |proj_r| p50 {0:N2} p90 {1:N2} max {2:N2} deg' -f (Pct $rd 0.5), (Pct $rd 0.9), (($rd | Measure-Object -Maximum).Maximum)
    }
    '   > 3 deg means the projection is drawn at a visibly different angle than the track ='
    '   the KNICK the operator sees. Compare the two lines: whichever is larger is wrong.'
}