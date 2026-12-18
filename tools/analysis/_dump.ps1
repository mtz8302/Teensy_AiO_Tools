param([string]$Filter = '2026-10-03 16-04*', [double]$FromS = 0, [double]$ToS = 1e9,
      [double]$MinV = 0.3, [int]$MaxRows = 60, [int]$Stride = 1)
. "$PSScriptRoot\HrLog.ps1"
# FORENSICS DUMP over a TIME WINDOW. Shows, per frame, how the wheel angle, the receiver's
# two headings and the bridge's own path heading relate:
#   wheel  = the angle the VWAS reports (should settle to ~0 on a straight stretch)
#   cog    = course over ground (the truth for the travel direction)
#   f2f    = fix-to-fix PATH heading (the bridge's own direction measurement)
#   att    = the receiver's HPR/dual heading (baseline azimuth)
#   psi    = the bridge's fused body heading = what becomes az_out = what AOG gets
# On straight driving: f2f - att should be a CONSTANT (the mount offset + side slip) and
# cog - att should be the same constant. A growing difference = the state walking away.
$f = @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)[0]
if ($null -eq $f) { "no log matches '$Filter.txt'"; return }
$d = Read-HrLog $f.FullName
"$($f.Name)   n=$($d.n)   window $FromS ... $ToS s"
'    k    t_s     v  wheel    cog    f2f    att    psi az_out  mount  slip | mrate yawbias  psiImu iflags iq iage src        state      rej      qf sat aQ'
$shown = 0; $idx = 0
for ($k = 0; $k -lt $d.n; $k++) {
    $ts = $d.t[$k] / 1000.0
    if ($ts -lt $FromS) { continue }
    if ($ts -gt $ToS) { break }
    if ($d.v_mps[$k] -lt $MinV) { continue }
    $idx++
    if (($idx % $Stride) -ne 0) { continue }
    if ($shown -ge $MaxRows) { break }
    '{0,5} {1,7:N1} {2,6:N2} {3,6:N1} {4,6:N1} {5,6:N1} {6,6:N1} {7,6:N1} {8,6:N1} {9,6:N1} {10,5:N1} | {11,5:N1} {12,7:N2} {13,6:N1} {14,6} {15,2} {16,4} {17,-9} {18,-9} {19,-8} {20,2} {21,3} {22,2}' -f `
        $k, $ts, $d.v_mps[$k], $d.wheel_deg[$k], $d.cog_deg[$k], $d.f2f_deg[$k], $d.att_hdg_deg[$k], `
        $d.psi_deg[$k], $d.az_out[$k], $d.mount_deg[$k], $d.slip_deg[$k], `
        $d.imurate[$k], $d.yawbias[$k], $d.psi_imu[$k], $d.imu_flags[$k], $d.imu_q[$k], $d.imu_age_ms[$k], `
        [string]$d.str.src[$k], [string]$d.str.state[$k], [string]$d.str.rej[$k], $d.qf[$k], $d.sats[$k], $d.att_q[$k]
    $shown++
}

. "$PSScriptRoot\HrLog.ps1"
# ATTITUDE FORENSICS: is the receiver's dual heading (att_hdg_deg = d.dualHeading, from the
# N4 $GNHPR sentence) disturbed, and does the OTHER sentence that carries the same physical
# quantity (uni_hdg = UNIHEADINGA field 3) agree? A 180 deg ambiguity or a wrong antenna
# assignment shows up as a disagreement between the two sentences, and the quality columns
# (qf, sats, uni_hdgsd, att_q) tell whether the receiver ADMITS the problem.
$f = @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)[0]
if ($null -eq $f) { "no log matches '$Filter.txt'"; return }
$d = Read-HrLog $f.FullName
"$($f.Name)   n=$($d.n)"
'    k    t_s     v    cog    att uni_hdg  uniSd uni_len  qf sat fQ    psi az_out  mount  ihoff  src        state      att_q snap hdg_res'
$shown = 0; $seen = 0
for ($k = 0; $k -lt $d.n; $k++) {
    if ($d.v_mps[$k] -lt $MinV) { continue }
    $seen++
    if ($seen -le $Skip) { continue }
    if ($shown -ge $Count) { break }
    '{0,5} {1,7:N1} {2,6:N2} {3,6:N1} {4,6:N1} {5,7:N1} {6,6:N2} {7,7:N3} {8,3} {9,3} {10,2} {11,6:N1} {12,6:N1} {13,6:N1} {14,6:N1} {15,-9} {16,-9} {17,5} {18,4} {19,7:N1}' -f `
        $k, ($d.t[$k] / 1000), $d.v_mps[$k], $d.cog_deg[$k], $d.att_hdg_deg[$k], $d.uni_hdg[$k], $d.uni_hdgsd[$k], $d.uni_len[$k], `
        $d.qf[$k], $d.sats[$k], $d.fixQ[$k], $d.psi_deg[$k], $d.az_out[$k], $d.mount_deg[$k], $d.imuhdgoff[$k], `
        [string]$d.str.src[$k], [string]$d.str.state[$k], $d.att_q[$k], $d.out_snap[$k], $d.hdg_res[$k]
    $shown++
}

