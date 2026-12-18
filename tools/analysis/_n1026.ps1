# _n1026.ps1 - Standard-Panel fuer die Fahrtlogs 2026-10-26 (Sitzung 10-26).
# Frage: bringen die letzten Fixes (B10.34...B10.58) uns den GRUNDZIELE-Zielen naeher?
# Zielzahlen (GRUNDZIELE 1.0, in Grad/s bzw. Grad, NICHT je Frame):
#   Rate  p99 |daz_out|/dt <= 1 Grad/s (Gerade; Kurven: max(1, k*omega_phys))
#   Band  p95 |Heading - Positionskurs| <= 0,5 Grad (gute Datenlage)
#   Position: kein Schritt > 0,15 m im Fahren
#   Roll: < 1 Grad je Frame
# Spalten: t_ms, v_mps, fixQ, az_out, az_src, roll_bridge_deg, raw_step, pub_step,
#          pub_lat/lon, att_q, uni_hdgsd, cr_resid, yr_raw, psi_deg, f2f_deg, slip_deg
param([string]$Filter = '2026-10-26*')
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'HrLog.ps1')

function P90([double[]]$x, [double]$q) {
    if ($x.Count -eq 0) { return [double]::NaN }
    $s = @($x | Sort-Object)
    return $s[[int][math]::Floor($q * ($s.Count - 1))]
}

foreach ($f in Get-ChildItem -Path $Root -File -Filter $Filter | Sort-Object Name) {
    $d = Read-HrLog $f.FullName
    $n = $d.n
    if ($n -lt 50) { continue }
    # --- Rate und Zeitbasis
    # az_out ist auf 0,1 Grad quantisiert -> je Frame ist 1 Grad/s die AUFLOESUNGSGRENZE.
    # Darum die Rate zusaetzlich ueber 0,5 s (5 Frames), das loest 0,2 Grad/s auf.
    $dt = @(); $azr = @(); $azr5 = @(); $rollr = @(); $pubst = @(); $rawst = @()
    $tReset = 0; $nAzOver1 = 0; $nAz5Over1 = 0; $nPubOver = 0; $nV = 0
    $la0 = $d.pub_lat[0] * 0.0174532925
    for ($i = 1; $i -lt $n; $i++) {
        $dd = ($d.t[$i] - $d.t[$i - 1]) / 1000.0
        if ($dd -le 0) { $tReset++; continue }
        if ($dd -gt 5) { continue }
        $dt += $dd
        $daz = [math]::Abs((Wrap180 ($d.az_out[$i] - $d.az_out[$i - 1])))
        $r = $daz / $dd
        $azr += $r
        if ($r -gt 1.0) { $nAzOver1++ }
        if ($i -ge 5) {
            $dd5 = ($d.t[$i] - $d.t[$i - 5]) / 1000.0
            if ($dd5 -gt 0.2 -and $dd5 -lt 2.0) {
                $r5 = [math]::Abs((Wrap180 ($d.az_out[$i] - $d.az_out[$i - 5]))) / $dd5
                $azr5 += $r5
                if ($r5 -gt 1.0) { $nAz5Over1++ }
            }
        }
        $rollr += ([math]::Abs($d.roll_bridge_deg[$i] - $d.roll_bridge_deg[$i - 1]) / $dd)
        # Positionsschritt aus der PUBLIZIERTEN Position (GRUNDZIELE: gegen v*dt)
        if ($d.pub_lat[$i] -ne 0 -and $d.pub_lat[$i - 1] -ne 0) {
            $dn = ($d.pub_lat[$i] - $d.pub_lat[$i - 1]) * 111320.0
            $de = ($d.pub_lon[$i] - $d.pub_lon[$i - 1]) * 111320.0 * [math]::Cos($la0)
            $st = [math]::Sqrt($dn * $dn + $de * $de)
            $pubst += $st
            if ($d.v_mps[$i] -gt 0.5) { $nV++; if ($st -gt 0.15) { $nPubOver++ } }
        }
    }
    $dts = @($dt | Sort-Object)
    $vt = @($d.v_mps | Sort-Object)
    $cr = @(); $cr0 = 0
    for ($i = 0; $i -lt $n; $i++) { if ($d.cr_resid[$i] -eq 0) { $cr0++ } else { $cr += $d.cr_resid[$i] } }
    $qfBad = 0; $attQ0 = 0; $creep = 0
    for ($i = 0; $i -lt $n; $i++) {
        if ($d.fixQ[$i] -lt 4) { $qfBad++ }
        if ($d.att_q[$i] -eq 0) { $attQ0++ }
        if ($d.v_mps[$i] -lt 0.6) { $creep++ }
    }
    "=== {0}" -f $f.Name
    "    HR {0,5} Saetze | {1,6:N0} s | {2,5:N1} Hz | v p50 {3,4:N2} m/s (Schleich {4,3:N0}%) | dt-Ausreisser(t<=0) {5}" -f `
        $n, (($d.t[$n - 1] - $d.t[0]) / 1000.0), (1.0 / $dts[[int]($dts.Count / 2)]), $vt[[int]($vt.Count / 2)], `
        (100.0 * $creep / $n), $tReset
    "    RATE je Frame |daz|/dt: p50 {0,5:N2} p99 {1,5:N2} max {2,6:N2} | ueber 1: {3,4:N1}%" -f `
        (P90 $azr 0.5), (P90 $azr 0.99), ($azr | Measure-Object -Maximum).Maximum, (100.0 * $nAzOver1 / [Math]::Max(1, $azr.Count))
    "    RATE 0,5-s-Fenster: p50 {0,5:N2} p90 {1,5:N2} p99 {2,5:N2} max {3,6:N2} Grad/s | ueber 1: {4,4} ({5,4:N1}%)" -f `
        (P90 $azr5 0.5), (P90 $azr5 0.9), (P90 $azr5 0.99), ($azr5 | Measure-Object -Maximum).Maximum, $nAz5Over1, (100.0 * $nAz5Over1 / [Math]::Max(1, $azr5.Count))
    "    POS   pub_step max {0,5:N2} p99 {1,5:N2} m | > 0,15 m bei v>0,5: {2,3} ({3,4:N2}%)" -f `
        ($pubst | Measure-Object -Maximum).Maximum, (P90 $pubst 0.99), $nPubOver, (100.0 * $nPubOver / [Math]::Max(1, $nV))
    "    ROLL  |droll|/dt p99 {0,5:N2} max {1,5:N2} Grad/s" -f (P90 $rollr 0.99), ($rollr | Measure-Object -Maximum).Maximum
    "    EMPF  fixQ<4 {0,4} ({1,4:N1}%) | att_q=0 {2,4} ({3,4:N1}%) | uni_hdgsd p50 {4,4:N2} p90 {5,4:N2} Grad" -f `
        $qfBad, (100.0 * $qfBad / $n), $attQ0, (100.0 * $attQ0 / $n), (P90 $d.uni_hdgsd 0.5), (P90 $d.uni_hdgsd 0.9)
    if ($cr.Count -gt 10) {
        "    cr_resid p50 {0,5:N2} p90 {1,5:N2} max {2,6:N2} Grad | 0 (nicht messbar) {3,4:N0}%" -f `
            (P90 $cr 0.5), (P90 $cr 0.9), ($cr | Measure-Object -Maximum).Maximum, (100.0 * $cr0 / $n)
    } else { "    cr_resid: keine gueltigen Werte" }
    # Quellenverteilung: wer hat in diesem Log die Ausgabe getragen?
    $srcCnt = @{}
    $pf = @()
    for ($i = 0; $i -lt $n; $i++) {
        $k = [int]$d.az_src[$i]
        if ($srcCnt.ContainsKey($k)) { $srcCnt[$k]++ } else { $srcCnt[$k] = 1 }
        if ($d.f2f_deg[$i] -ne 0) { $pf += [math]::Abs((Wrap180 ($d.psi_deg[$i] - $d.f2f_deg[$i]))) }
    }
    $srcTxt = (($srcCnt.GetEnumerator() | Sort-Object Name | ForEach-Object { '{0}:{1:N0}%' -f $_.Key, (100.0 * $_.Value / $n) }) -join ' ')
    "    QUELLE az_src  {0}" -f $srcTxt
    "    SLIP  slip_deg p50 {0,5:N2} p90 {1,5:N2} | |psi-f2f| p50 {2,5:N2} p90 {3,5:N2} Grad" -f `
        (P90 $d.slip_deg 0.5), (P90 $d.slip_deg 0.9), (P90 $pf 0.5), (P90 $pf 0.9)
    ""
}
