param([string]$Filter = '2026-10-14*', [double]$MinV = 0.3)
# ---------------------------------------------------------------------------------
# b_chain.ps1 - B-KETTE, QUELLENWAHL und VWAS je Fahrt (2026-10-14)
# ---------------------------------------------------------------------------------
# Frage: WER fuehrt die Ausgabe (az_src), war die Ring-Sehne gueltig, wie lang war sie,
# wie gross der Nachlauf - und was macht der VWAS-Beobachter (zo_st/vwas_trim)? Ausserdem:
# stimmt die Empfaenger-Geschwindigkeit mit Weg/Zeit ueberein (v_ratio)?
# Die v_ratio wird HIER aus lat/lon/t_ms gerechnet - genau deshalb braucht das Log keine
# eigene Spalte (Spalten-Audit 10-14).
#
# Aufruf: powershell -NoProfile -ExecutionPolicy Bypass -File tools\analysis\b_chain.ps1 -Filter '2026-10-14*'
# Spalten: state, az_src, src, pc_ok, pc_len, pc_lag, travel_wit, zo_st, vwas_trim,
#          enc_off, mdev, mgate, v_mps, lat, lon, t_ms
# ---------------------------------------------------------------------------------
. "$PSScriptRoot\HrLog.ps1"

function Shares($arr, [int]$idx) {
    if ($null -eq $arr) { return 0.0 }
    $c = 0; foreach ($x in $arr) { if ($x -eq $idx) { $c++ } }
    if ($arr.Count -eq 0) { return 0.0 }
    return 100.0 * $c / $arr.Count
}
function ShareTrue($arr) {
    if ($null -eq $arr) { return 0.0 }
    $c = 0; foreach ($x in $arr) { if ($x -eq 1) { $c++ } }
    if ($arr.Count -eq 0) { return 0.0 }
    return 100.0 * $c / $arr.Count
}

$roots = @((Get-Location).Path, (Join-Path $PSScriptRoot '..\..'))
$logs = @()
foreach ($r in $roots) {
    $logs += @(Get-ChildItem -Path $r -File -Filter "$Filter.txt" -ErrorAction SilentlyContinue)
}
$logs = @($logs | Sort-Object FullName -Unique)
if ($logs.Count -eq 0) { "kein Log fuer '$Filter.txt'"; return }
foreach ($lg in $logs) {
    $d = Read-HrLog $lg.FullName
    $n = $d.n
    if ($n -lt 50) { continue }
    # Fahrt-Frames
    $drv = @()
    for ($i = 0; $i -lt $n; $i++) { if ($d.v_mps[$i] -ge $MinV) { $drv += $i } }
    $isB = { param($i) ($d.str.state[$i] -eq 'BRIDGE') -or ($d.str.state[$i] -eq 'COAST') }
    $idxA = @(); $idxB = @()
    foreach ($i in $drv) { if (& $isB $i) { $idxB += $i } else { if ($d.str.state[$i] -eq 'LIVE') { $idxA += $i } } }

    "=== $($lg.Name)"
    "   Fahrt-Frames (v>=$MinV): $($drv.Count) von $n   |   A LIVE $($idxA.Count)   B BRIDGE/COAST $($idxB.Count)"
    # 1) Quellen
    $azSrcAll = @($drv | ForEach-Object { $d.az_src[$_] })
    $azSrcB = @($idxB | ForEach-Object { $d.az_src[$_] })
    "   az_src (alle Fahrt): Lage {0:N0} % | Ring-Kurs {1:N0} % | Witness {2:N0} % | halten {3:N0} %" -f (Shares $azSrcAll 0), (Shares $azSrcAll 1), (Shares $azSrcAll 2), (Shares $azSrcAll 3)
    if ($idxB.Count -gt 0) { "   az_src (nur B)     : Lage {0:N0} % | Ring-Kurs {1:N0} % | Witness {2:N0} % | halten {3:N0} %" -f (Shares $azSrcB 0), (Shares $azSrcB 1), (Shares $azSrcB 2), (Shares $azSrcB 3) }
    # 2) Sehne
    $okA = ShareTrue @($idxA | ForEach-Object { $d.pc_ok[$_] })
    $okB = ShareTrue @($idxB | ForEach-Object { $d.pc_ok[$_] })
    $lenB = @($idxB | ForEach-Object { $d.pc_len[$_] } | Where-Object { $_ -gt 0 })
    $lagB = @($idxB | ForEach-Object { [math]::Abs($d.pc_lag[$_]) })
    "   Sehne gueltig       : A {0:N0} % | B {1:N0} %   |  pc_len in B p50 {2:N1} m (n={3})  |  |pc_lag| in B p50 {4:N1} p90 {5:N1} Grad" -f $okA, $okB, (Pct $lenB 0.5), $lenB.Count, (Pct $lagB 0.5), (Pct $lagB 0.9)
    # 3) Witness
    $wit = @($drv | ForEach-Object { if ($d.travel_wit[$_] -ge 0) { 1 } else { 0 } })
    "   travel_wit gueltig  : {0:N0} % der Fahrt-Frames" -f (ShareTrue $wit)
    # 4) VWAS
    $zo = @($drv | ForEach-Object { $d.zo_st[$_] })
    $trim = @($drv | ForEach-Object { $d.vwas_trim[$_] })
    $trAbs = @($trim | ForEach-Object { [math]::Abs($_) })
    $mdev = @($drv | ForEach-Object { [math]::Abs($d.mdev[$_] ) })
    "   VWAS                : zo_st 0={0:N0}% 1={1:N0}% 2={2:N0}% 3={3:N0}%   |  vwas_trim p50 {4:N2} p90 {5:N2} max {6:N2} Grad  |  |mdev| p50 {7:N2}" -f (Shares $zo 0), (Shares $zo 1), (Shares $zo 2), (Shares $zo 3), (Pct $trim 0.5), (Pct $trim 0.9), ($trAbs | Measure-Object -Maximum).Maximum, (Pct $mdev 0.5)
    # 5) Geschwindigkeit aus Weg/Zeit (ohne eigene Spalte)
    $cosl = [math]::Cos($d.lat[0] * 0.017453292519943295)
    $vpos = @(); $vrat = @()
    for ($i = 10; $i -lt $n; $i++) {
        $dt = ($d.t_ms[$i] - $d.t_ms[$i - 10]) * 0.001
        if ($dt -lt 0.2) { continue }
        $dn = ($d.lat[$i] - $d.lat[$i - 10]) * 111320.0
        $de = ($d.lon[$i] - $d.lon[$i - 10]) * 111320.0 * $cosl
        $vp = [math]::Sqrt($dn * $dn + $de * $de) / $dt
        $vpos += $vp
        if ($d.v_mps[$i] -gt 0.2) { $vrat += ($vp / $d.v_mps[$i]) }
    }
    $bad = @($vrat | Where-Object { [math]::Abs($_ - 1.0) -gt 0.25 })
    "   v (Weg/Zeit 1 s)    : p50 {0:N2} m/s  |  Empfaenger p50 {1:N2} m/s  |  Verhaeltnis p50 {2:N2} p90 {3:N2}  |  |ratio-1|>0,25: {4:N1} %" -f (Pct $vpos 0.5), (Pct @($drv | ForEach-Object { $d.v_mps[$_] }) 0.5), (Pct $vrat 0.5), (Pct $vrat 0.9), (100.0 * $bad.Count / [math]::Max(1, $vrat.Count))
}
