# _a1109_simrun.ps1 - 2026-11-09. EINE Variante im Host-Simulator fahren und bewerten.
#
# Der Simulator (.pio\build\sim\program.exe) enthaelt die ECHTE HeadingBridge + WheelAngleFusion
# (VWAS) als Kopie der Firmware. Er laesst sich ohne Rebuild ueber Umgebungsvariablen stellen:
#   SIM_OUT_MA_MS          Boxcar-Mittel vor der Kette (Default 300 ms, 0 = aus)
#   SIM_OUT_RESID_FACTOR   Faktor des Ratenbegrenzers auf den Residual
#   SIM_FENCE_K            Faktor des Zauns (0 = aus)
#   SIM_A10_OFF            A10-Stufe (Glaettung nach gemessenem Rauschen) aus
#   SIM_ART_TAU/_K/_AVG_N/_BOUND/_APPLY   ART-Stufe (adaptiv)
#   SIM_LEAD_ANY           Vorhalt immer
#   SIM_VEH_TYPE           Fahrzeugtyp erzwingen (0 = Ackermann/Fendt, 2 = Knicklenker)
#   SIM_WHEELBASE, SIM_ANT_PIVOT, SIM_MAX_STEER
#
# Bewertet werden (alle Groessen aus dem VIRTUELLEN Log, also der Sim-Ausgabe):
#   Rate  = |d az_out|/dt   (was AOG sieht)      -> Ziel p99 <= 1 Grad/s
#   Treue = Streuung von (az_out - Positionskurs) nach Offset-Abzug -> Ziel p95 <= 0,5 Grad
#   Roll  = Spanne und Frame-Sprung
#   Lenk  = |d wheel|/dt (VWAS) und |d aog_tgt|/dt, wenn AOG-Feed im Log war
param(
    [Parameter(Mandatory = $true)][string]$Log,
    [Parameter(Mandatory = $true)][string]$Name,
    [string[]]$Set = @(),
    [string]$Out = '',
    [int]$MaxFrames = 0
)
$Env = @{}
foreach ($kv in $Set) {
    $i = $kv.IndexOf('=')
    if ($i -gt 0) { $Env[$kv.Substring(0, $i)] = $kv.Substring($i + 1) }
}
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
Set-Location $root
$exe = Join-Path $root '.pio\build\sim\program.exe'
if (-not (Test-Path $exe)) { throw "Simulator nicht gebaut: $exe" }
$src = Join-Path $root $Log
if (-not (Test-Path $src)) { throw "Log fehlt: $src" }
if ($Out -eq '') { $Out = "_a1109_virt_$Name.txt" }
$outPath = Join-Path $root $Out

# --- Variante fahren
$saved = @{}
foreach ($k in $Env.Keys) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, [string]$Env[$k]) }
$null = & $exe $src $outPath 127.0.0.1 nofeed 2>&1
foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
if (-not (Test-Path $outPath)) { throw "kein virtuelles Log entstanden: $outPath" }

# --- auswerten
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }
$mm = 111320.0

$rows = [regex]::Matches([IO.File]::ReadAllText($outPath), '(?:^|>)HR,(?<r>[^<]*)')
$n = $rows.Count
if ($MaxFrames -gt 0 -and $n -gt $MaxFrames) { $n = $MaxFrames }

$t = New-Object double[] $n; $v = New-Object double[] $n; $az = New-Object double[] $n
$rb = New-Object double[] $n; $wh = New-Object double[] $n; $tg = New-Object double[] $n
$lat = New-Object double[] $n; $lon = New-Object double[] $n
for ($i = 0; $i -lt $n; $i++) {
    $p = $rows[$i].Groups['r'].Value.Split(',')
    if ($p.Count -lt 120) { $t[$i] = [double]::NaN; continue }
    $t[$i] = N $p[0]; $v[$i] = N $p[3]; $az[$i] = N $p[48]; $rb[$i] = N $p[47]
    $wh[$i] = N $p[10]; $tg[$i] = N $p[49]; $lat[$i] = N $p[1]; $lon[$i] = N $p[2]
}
Set-Content -Path (Join-Path $root "_a1109_last_meta.txt") -Value "$Name|$outPath|$n"

$rAz = New-Object System.Collections.Generic.List[double]
$rWh = New-Object System.Collections.Generic.List[double]
$rTg = New-Object System.Collections.Generic.List[double]
$dRoll = New-Object System.Collections.Generic.List[double]
$rbv = New-Object System.Collections.Generic.List[double]
for ($k = 1; $k -lt $n; $k++) {
    if (($t[$k] -ne $t[$k]) -or ($t[$k - 1] -ne $t[$k - 1])) { continue }
    $dt = ($t[$k] - $t[$k - 1]) / 1000.0
    if ($dt -lt 0.02 -or $dt -gt 0.5) { continue }
    if (-not ($v[$k] -gt 0.3) -or -not ($v[$k - 1] -gt 0.3)) { continue }
    if (($az[$k] -eq $az[$k]) -and ($az[$k - 1] -eq $az[$k - 1])) { $rAz.Add([math]::Abs((W ($az[$k] - $az[$k - 1]))) / $dt) }
    if (($wh[$k] -eq $wh[$k]) -and ($wh[$k - 1] -eq $wh[$k - 1])) { $rWh.Add([math]::Abs($wh[$k] - $wh[$k - 1]) / $dt) }
    if (($tg[$k] -eq $tg[$k]) -and ($tg[$k - 1] -eq $tg[$k - 1]) -and [math]::Abs($tg[$k]) -lt 900) { $rTg.Add([math]::Abs($tg[$k] - $tg[$k - 1]) / $dt) }
    if (($rb[$k] -eq $rb[$k]) -and ($rb[$k - 1] -eq $rb[$k - 1])) { $dRoll.Add([math]::Abs($rb[$k] - $rb[$k - 1])) }
}
for ($k = 0; $k -lt $n; $k++) { if ($rb[$k] -eq $rb[$k]) { $rbv.Add($rb[$k]) } }

# --- Treue gegen den Positionskurs (1-s-Basis, korrigiert um den Median-Offset)
$crs = New-Object double[] $n
$j2 = 1
for ($k = 0; $k -lt $n; $k++) {
    if ($j2 -le $k) { $j2 = $k + 1 }
    while (($j2 -lt $n) -and (($t[$j2] - $t[$k]) -lt 1000)) { $j2++ }
    if (($j2 -ge $n) -or ([math]::Abs($lat[$k]) -lt 1.0)) { $crs[$k] = [double]::NaN; continue }
    $cl = [math]::Cos($lat[$k] * [math]::PI / 180)
    $crs[$k] = [math]::Atan2((($lon[$j2] - $lon[$k]) * $mm * $cl), (($lat[$j2] - $lat[$k]) * $mm)) * 180 / [math]::PI
}
$dif = New-Object System.Collections.Generic.List[double]
for ($k = 0; $k -lt $n; $k++) {
    if (($v[$k] -lt 1.0) -or ($az[$k] -ne $az[$k]) -or ($crs[$k] -ne $crs[$k])) { continue }
    $dif.Add((W ($az[$k] - $crs[$k])))
}
$off = P $dif 0.5
$dev = New-Object System.Collections.Generic.List[double]
foreach ($x in $dif) { $dev.Add([math]::Abs($x - $off)) }
$sd = [double]::NaN
if ($dev.Count -gt 10) {
    $m = ($dev | Measure-Object -Average).Average
    $s = 0.0; foreach ($x in $dev) { $s += ($x - $m) * ($x - $m) }
    $sd = [math]::Sqrt($s / ($dev.Count - 1))
}

'{0,-14} n={1,5} | Rate p50 {2,5:N2} p90 {3,5:N2} p99 {4,6:N1} max {5,6:N1} | >1/s {6,5:N1}% | Treue sd {7,5:N2} p95 {8,5:N2} | Roll {9,5:N1}..{10,5:N1} Sprung p99 {11,4:N2} | VWAS p90 {12,5:N1} | AOG-Soll p90 {13,5:N1}' -f `
    $Name, $dev.Count, (P $rAz 0.5), (P $rAz 0.9), (P $rAz 0.99), (P $rAz 1.0), `
    (100.0 * (@($rAz | Where-Object { $_ -gt 1.0 }).Count) / [Math]::Max(1, $rAz.Count)), `
    $sd, (P $dev 0.95), (P $rbv 0.0), (P $rbv 1.0), (P $dRoll 0.99), (P $rWh 0.9), (P $rTg 0.9)
