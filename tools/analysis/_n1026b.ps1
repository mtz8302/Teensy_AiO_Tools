# _n1026b.ps1 - Ereignis-Suche in den 10-26-Logs (Sitzung 10-26).
# Drei Betreiberbefunde: (1) Reboot in 16-00, (2) "vorwaerts/rueckwaerts nicht erkannt,
# voellig falsche Position" in 16-13, (3) leichte Schraegfahrt in 16-07/16-11.
# Messgroessen aus GRUNDZIELE 1.0:
#   Positionssprung = Schritt der publizierten Position GEGEN v*dt (Ueberschuss), > 0,15 m = Befund
#   Schraeglage     = travel - (az_out + Offset), Offset empirisch bestimmt (Konvention pruefen)
# Spalten: pub_lat/pub_lon, v_mps, az_out, travel, ps_deg, f2f_deg, az_src, rev, dirchg, cr_resid
param([string]$Filter = '2026-10-26*', [int]$Top = 6)
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'HrLog.ps1')

function P90([double[]]$x, [double]$q) {
    if ($x.Count -eq 0) { return [double]::NaN }
    $s = @($x | Sort-Object); return $s[[int][math]::Floor($q * ($s.Count - 1))]
}

foreach ($f in Get-ChildItem -Path $Root -File -Filter $Filter | Sort-Object Name) {
    $d = Read-HrLog $f.FullName
    $n = $d.n
    if ($n -lt 50) { continue }
    $la0 = $d.pub_lat[0] * 0.0174532925
    $sec = @(); $ev = @()
    for ($i = 1; $i -lt $n; $i++) {
        if ($d.pub_lat[$i] -eq 0 -or $d.pub_lat[$i - 1] -eq 0) { continue }
        $dd = ($d.t[$i] - $d.t[$i - 1]) / 1000.0
        if ($dd -le 0 -or $dd -gt 5) { continue }
        $dn = ($d.pub_lat[$i] - $d.pub_lat[$i - 1]) * 111320.0
        $de = ($d.pub_lon[$i] - $d.pub_lon[$i - 1]) * 111320.0 * [math]::Cos($la0)
        $st = [math]::Sqrt($dn * $dn + $de * $de)
        $ex = $st - $d.v_mps[$i] * $dd
        $sec += $ex
        if ($ex -gt 0.15) { $ev += [pscustomobject]@{ i = $i; ex = $ex; st = $st; t = $d.t[$i]; v = $d.v_mps[$i] } }
    }
    "=== {0}" -f $f.Name
    "    UEBERSCHUSS Schritt - v*dt:  p50 {0,5:N3}  p99 {1,5:N3}  max {2,5:N2} m | > 0,15 m: {3,4} Frames" -f `
        (P90 $sec 0.5), (P90 $sec 0.99), ($sec | Measure-Object -Maximum).Maximum, $ev.Count
    if ($ev.Count -gt 0) {
        "    die {0} groessten (Zeit, v, Schritt, Ueberschuss, az_src, rev, dirchg, cr_resid):" -f [Math]::Min($Top, $ev.Count)
        foreach ($e in ($ev | Sort-Object -Property ex -Descending | Select-Object -First $Top)) {
            $i = $e.i
            "      t={0,7:N1}s v={1,4:N2} Schritt={2,5:N2} Ueberschuss={3,5:N2} src={4} rev={5} dirchg={6} cr={7,6:N2}" -f `
                ($e.t / 1000.0), $e.v, $e.st, $e.ex, $d.az_src[$i], $d.rev[$i], $d.dirchg[$i], $d.cr_resid[$i]
        }
    }
    # Schraeglage-Konvention bestimmen: welcher Offset macht travel und az_out vergleichbar?
    $offBest = 0.0; $p90Best = 1e9; $valsBest = @()
    foreach ($off in @(0.0, 88.0, -88.0, 90.0, -90.0, 180.0)) {
        $v = @()
        for ($i = 1; $i -lt $n; $i++) {
            if ($d.v_mps[$i] -lt 1.0 -or $d.travel[$i] -eq 0) { continue }
            $v += [math]::Abs((Wrap180 ($d.travel[$i] - ($d.az_out[$i] + $off))))
        }
        $p = P90 $v 0.9
        if ($p -lt $p90Best) { $p90Best = $p; $offBest = $off; $valsBest = $v }
    }
    "    SCHRAEGLAGE (Offset {0,5:N0} Grad) |travel - az_out| p50 {1,5:N2} p90 {2,5:N2} Grad bei v>1 m/s (n={3})" -f `
        $offBest, (P90 $valsBest 0.5), $p90Best, $valsBest.Count
    # Kursvergleich psi <-> f2f (nur wenn f2f gueltig)
    $pf = @(); $tr = @()
    for ($i = 0; $i -lt $n; $i++) {
        if ($d.f2f_deg[$i] -ne 0) { $pf += [math]::Abs((Wrap180 ($d.psi_deg[$i] - $d.f2f_deg[$i]))) }
        if ($d.travel[$i] -ne 0) { $tr += [math]::Abs((Wrap180 ($d.az_out[$i] - $d.travel[$i]))) }
    }
    "    |psi-f2f| p50 {0,6:N2} p90 {1,6:N2} | |az_out-travel| p50 {2,6:N2} p90 {3,6:N2} Grad" -f `
        (P90 $pf 0.5), (P90 $pf 0.9), (P90 $tr 0.5), (P90 $tr 0.9)
    ""
}
