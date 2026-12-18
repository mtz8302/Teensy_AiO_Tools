# _a1109_v3.ps1 - 2026-11-09. V3-Analyse: Deckel an den ECHTEN Lenkwinkel binden.
#
# Ausgangslage (B11.23a/B11.24d): `wheelQualityOkState` ist im Feld immer false (wq = 0), also
# rechnet kinematicRateBoundDegS() mit `config.rateLimitWheelFallbackDeg = 15 Grad` - einem
# KONSTANTEN Ersatzlenkwinkel. Folge: der Deckel ist
#    auf der GERADEN zu weit  (15 Grad erlaubt, obwohl das Rad gerade steht)
#    in ENGEN KURVEN zu eng   (dort ist der echte Lenkwinkel 25...40 Grad)
#
# Dieses Werkzeug rechnet beide Varianten gegen den tatsaechlichen Lenkwinkel (Spalte 10) und
# prueft die Kurven mit dem Positionskurs als unabhaengigem Zeugen:
#   allowed_fb   = wie geloggt (rl_allowed, Spalte 82)  = Deckel HEUTE
#   allowed_real = 57.2958 * v * tan(|wheel|+slack)/L + margin   (Ackermann)
#                  57.2958 * v * sin((|wheel|+slack)/2)/(L/2) + margin  (Knicklenker, veh_type 2)
#   omega_pos    = Kursrate aus den Positionen (1-s-Basis) = was die Maschine WIRKLICH dreht
#
# Spalten (0-basiert): 0 t | 1 lat | 2 lon | 3 v | 10 wheel | 82 rl_allowed | 83 rl_clip | 124 veh_type
param(
    [string]$Filter = '2026-11-09*.txt',
    [double]$WheelbaseM = 2.50,
    [double]$MarginDegS = 2.0,
    [double]$SlackDeg = 2.0
)
$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function P($l, $q) { $a = @($l | Where-Object { $_ -eq $_ } | Sort-Object); if ($a.Count -eq 0) { return [double]::NaN }; $a[[int][math]::Floor($q * ($a.Count - 1))] }
$mm = 111320.0
$RAD = 0.017453292519943295

foreach ($f in @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $n = $rows.Count
    if ($n -lt 300) { continue }
    $t = New-Object double[] $n; $v = New-Object double[] $n; $wh = New-Object double[] $n
    $al = New-Object double[] $n; $lat = New-Object double[] $n; $lon = New-Object double[] $n
    $vt = 0.0
    for ($i = 0; $i -lt $n; $i++) {
        $p = $rows[$i].Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { $t[$i] = [double]::NaN; continue }
        $t[$i] = N $p[0]; $v[$i] = N $p[3]; $wh[$i] = N $p[10]; $al[$i] = N $p[82]
        $lat[$i] = N $p[1]; $lon[$i] = N $p[2]; $vt = N $p[124]
    }
    $artic = ($vt -eq 2.0)

    # Kursrate aus den Positionen (1-s-Basis)
    $crs = New-Object double[] $n; $j2 = 1
    for ($k = 0; $k -lt $n; $k++) {
        if ($j2 -le $k) { $j2 = $k + 1 }
        while (($j2 -lt $n) -and (($t[$j2] - $t[$k]) -lt 1000)) { $j2++ }
        if (($j2 -ge $n) -or ([math]::Abs($lat[$k]) -lt 1.0)) { $crs[$k] = [double]::NaN; continue }
        $cl = [math]::Cos($lat[$k] * [math]::PI / 180)
        $crs[$k] = [math]::Atan2((($lon[$j2] - $lon[$k]) * $mm * $cl), (($lat[$j2] - $lat[$k]) * $mm)) * 180 / [math]::PI
    }
    function AllowedReal([double]$wheelDeg, [double]$vMps, [bool]$art, [double]$L, [double]$slack, [double]$margin) {
        $w = [math]::Abs($wheelDeg) + $slack
        if ($w -gt 60.0) { $w = 60.0 }
        if ($artic) { return 57.29577951308232 * $vMps * [math]::Sin(0.5 * $w * $RAD) / (0.5 * $L) + $margin }
        return 57.29577951308232 * $vMps * [math]::Tan($w * $RAD) / $L + $margin
    }

    $wheelAbs = New-Object System.Collections.Generic.List[double]
    $fb = New-Object System.Collections.Generic.List[double]
    $rl = New-Object System.Collections.Generic.List[double]
    $tight = 0; $tot = 0
    $brakeNow = 0; $brakeNew = 0; $curves = 0
    for ($k = 1; $k -lt $n; $k++) {
        if (-not ($v[$k] -gt 0.05)) { continue }
        if (($wh[$k] -ne $wh[$k]) -or ($al[$k] -ne $al[$k])) { continue }
        $aReal = AllowedReal $wh[$k] $v[$k] $artic $WheelbaseM $SlackDeg $MarginDegS
        $wheelAbs.Add([math]::Abs($wh[$k]))
        $fb.Add($al[$k]); $rl.Add($aReal)
        $tot++
        if ($aReal -lt $al[$k]) { $tight++ }
        # Kurve? Kursrate aus Positionen
        if (($crs[$k] -eq $crs[$k]) -and ($crs[$k - 1] -eq $crs[$k - 1])) {
            $dt = ($t[$k] - $t[$k - 1]) / 1000.0
            if ($dt -gt 0.05 -and $dt -lt 0.2) {
                $om = [math]::Abs((W ($crs[$k] - $crs[$k - 1]))) / $dt
                if (($om -gt 5.0) -and ($v[$k] -gt 2.0)) {
                    $curves++
                    if ($al[$k] -lt $om) { $brakeNow++ }
                    if ($aReal -lt $om) { $brakeNew++ }
                }
            }
        }
    }
    ''
    '=== {0}   (n {1}, {2}, L {3:N2} m)' -f $f.Name, $n, $(if ($artic) { 'ARTICULATED (Knicklenker)' } else { 'Ackermann' }), $WheelbaseM
    '   |Lenkwinkel| im Log : p50 {0,5:N1} p90 {1,5:N1} p99 {2,5:N1} Grad' -f (P $wheelAbs 0.5), (P $wheelAbs 0.9), (P $wheelAbs 0.99)
    '   Deckel HEUTE (15-Grad-Fallback) : p50 {0,6:N1} p90 {1,6:N1} Grad/s' -f (P $fb 0.5), (P $fb 0.9)
    '   Deckel mit ECHTEM Lenkwinkel    : p50 {0,6:N1} p90 {1,6:N1} Grad/s' -f (P $rl 0.5), (P $rl 0.9)
    '   enger als heute: {0} von {1} Frames ({2:N1} %)  -> dort wuerde V3 die Spitzen kappen' -f $tight, $tot, (100.0 * $tight / [Math]::Max(1, $tot))
    '   Kurvenframes (|omega_pos| > 5 Grad/s): {0} | davon heute gebremst {1} ({2:N1} %) | mit echtem Lenkwinkel {3} ({4:N1} %)' -f `
        $curves, $brakeNow, (100.0 * $brakeNow / [Math]::Max(1, $curves)), $brakeNew, (100.0 * $brakeNew / [Math]::Max(1, $curves))
}
