# _a1109_v3param.ps1 - Bringt Parameter-Schrauben an V3 etwas? (2026-11-10)
#
# FRAGE (Betreiber): "v1 ist gut. bringt es etwas, bei v3 an den parametern zu schrauben?"
#
# AUSGANGSLAGE (B11.23a/B11.24d/B11.26): im Feld ist `wheelQualityOkState` IMMER false
# (wq = 0 in allen acht Logs), also rechnet kinematicRateBoundDegS() mit
#    wheelUse = config.rateLimitWheelFallbackDeg   (Build-Wert 15,0 Grad, HeadingBridge.h:484)
# `rateLimitWheelSlackDeg` (2,0) wirkt NUR im vertrauten Zweig, im Feld also NIE;
# `rateLimitPathFactor`/`-AttFactor` gehoeren zu includeRaises=true und sind fuer die
# AUSGABE-Sperre aus (KinematicRateBoundDegS(false), B10.21).
# => Im Feld ist `rateLimitWheelFallbackDeg` der EINZIGE Stellhebel dieser Schranke.
#
# GERECHNET WIRD
#   allowed(fb) = 57.29578 * v * tan(fb) / L + margin      (HeadingBridge.cpp:1324-1325)
#   omega       = |az_out(t) - az_out(t-1)| / dt           (tatsaechliche Ausgaberate)
#   gebremst    = omega > allowed
# L = 2,50 m (Build-Fallback, :1321). effWheelbaseFac steckt nicht drin - er verschiebt
# alle Varianten gleich und kippt deshalb keinen Vergleich.
#
# GETRENNT NACH FAHRZUSTAND (nur Frames mit v > MinV):
#   Gerade: |omega| <= 1,5 Grad/s  -> hier SOLL gebremst werden (Spitzen)
#   Kurve : |omega| >= 5,0 Grad/s  -> hier DARF nicht gebremst werden

[CmdletBinding()]
param(
    [string[]]$Files = @('2026-11-09*.txt'),
    [double[]]$Fallbacks = @(15.0, 12.0, 10.0, 8.0, 6.0, 5.0, 4.0, 3.0),
    [double]$Margin = 2.0,
    [double]$L = 2.50,
    [double]$KurveDegS = 5.0,
    [double]$GeradeDegS = 1.5,
    [double]$MinV = 2.0
)

$inv = [Globalization.CultureInfo]::InvariantCulture
$fl  = [Globalization.NumberStyles]::Float
function N([string]$s) {
    $v = 0.0
    if ([double]::TryParse($s, $fl, $inv, [ref]$v)) { return $v }
    return [double]::NaN
}

function P($list, [double]$q) {
    $a = @($list | Where-Object { $_ -eq $_ } | Sort-Object)
    if ($a.Count -eq 0) { return [double]::NaN }
    return $a[[int][math]::Floor($q * ($a.Count - 1))]
}

# ---- Spalten: der Regex beginnt NACH "HR,", also ist p[i] == Spalte i+2 ---------------
#   p[0]=t_ms  p[3]=v_mps  p[6]=roll_deg  p[7]=qf  p[10]=wheel_deg  p[48]=az_out
#   p[124]=veh_type   (empirisch geprueft am 11-09-PP-Log, siehe B11.31)
$COL_V = 3; $COL_AZOUT = 48; $COL_WHEEL = 10; $COL_VEHTYPE = 124
$RAD2DEG = 57.29577951308232

# ---- alle Frames mit v, omega und Fahrzeugtyp einlesen -------------------------------
$rows = New-Object System.Collections.Generic.List[object]
foreach ($pat in $Files) {
    foreach ($f in (Get-ChildItem -File -Filter $pat | Sort-Object Name)) {
        $txt = [IO.File]::ReadAllText($f.FullName)
        $prevAz = [double]::NaN; $prevT = 0.0; $vt = 0.0
        foreach ($m in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
            $p = $m.Groups['r'].Value.Split(',')
            if ($p.Count -lt 120) { continue }
            $az = N $p[$COL_AZOUT]; $t = N $p[0]; $v = N $p[$COL_V]; $w = N $p[$COL_WHEEL]
            if ($p.Count -gt $COL_VEHTYPE) { $vt = N $p[$COL_VEHTYPE] }
            if (($az -eq $az) -and ($prevAz -eq $prevAz)) {
                $dt = ($t - $prevT) / 1000.0
                if ($dt -gt 0.0) {
                    $rows.Add([pscustomobject]@{
                        Veh = $vt; V = $v; Wheel = $w
                        Omega = [math]::Abs($az - $prevAz) / $dt
                    })
                }
            }
            $prevAz = $az; $prevT = $t
        }
    }
}
if ($rows.Count -eq 0) { throw 'keine Frames gelesen' }
$fendt = @($rows | Where-Object { $_.Veh -eq 0 })
Write-Output ('Frames gesamt {0}   davon Ackermann (veh 0) {1}' -f $rows.Count, $fendt.Count)
Write-Output ''

# ---- eine Variante auswerten --------------------------------------------------------
function Eval-Fb($set, [double]$fb) {
    $slope = $RAD2DEG * [math]::Tan($fb * [math]::PI / 180.0) / $L
    $tot = 0; $clip = 0; $gT = 0; $gC = 0; $kT = 0; $kC = 0
    $allowed = New-Object System.Collections.Generic.List[double]
    foreach ($r in $set) {
        $a = $slope * [math]::Max(0.0, $r.V) + $Margin
        $allowed.Add($a); $tot++
        $c = ($r.Omega -gt $a)
        if ($c) { $clip++ }
        if ($r.V -gt $MinV) {
            if ($r.Omega -ge $KurveDegS) { $kT++; if ($c) { $kC++ } }
            elseif ($r.Omega -le $GeradeDegS) { $gT++; if ($c) { $gC++ } }
        }
    }
    [pscustomobject]@{
        P50 = (P $allowed 0.5); P90 = (P $allowed 0.9)
        Clip = 100.0 * $clip / [math]::Max(1, $tot)
        Gerade = $(if ($gT -gt 0) { 100.0 * $gC / $gT } else { [double]::NaN }); GeradeN = $gT
        Kurve  = $(if ($kT -gt 0) { 100.0 * $kC / $kT } else { [double]::NaN }); KurveN  = $kT
    }
}

Write-Output '=== ACKERMANN (veh 0): Sweep ueber rateLimitWheelFallbackDeg ==='
Write-Output ('{0,7} | {1,8} | {2,8} | {3,8} | {4,20} | {5,20}' -f 'fb[deg]', 'allowed', 'allowed', 'Clip', 'Gerade (v>2)', 'Kurve (v>2)')
Write-Output ('{0,7} | {1,8} | {2,8} | {3,8} | {4,20} | {5,20}' -f '', 'p50', 'p90', 'alle [%]', 'gebremst [%]', 'gebremst [%]')
Write-Output ('-' * 84)
foreach ($fb in $Fallbacks) {
    $r = Eval-Fb $fendt $fb
    Write-Output ('{0,7:N1} | {1,8:N2} | {2,8:N2} | {3,8:N2} | {4,11:N2} (n={5,-5}) | {6,11:N2} (n={7,-5})' -f `
        $fb, $r.P50, $r.P90, $r.Clip, $r.Gerade, $r.GeradeN, $r.Kurve, $r.KurveN)
}

# === KONTROLLE: was wuerde der ECHTE Lenkwinkel erlauben (V3, B11.26)? ==================
# V3 = allowed aus dem gemessenen |wheel| + slack statt aus dem konstanten Fallback.
# Im Feld ist das heute NICHT erreichbar (wq = 0) - die Zeile zeigt nur, wo die Reise
# hingeht und ob sich der Umbau ueberhaupt lohnt.
$v3 = New-Object System.Collections.Generic.List[double]
$v3t = 0; $v3c = 0; $gT = 0; $gC = 0; $kT = 0; $kC = 0
foreach ($r in $fendt) {
    if (($r.Wheel -ne $r.Wheel) -or ($r.V -le 0.0)) { continue }
    $wu = [math]::Abs($r.Wheel) + 2.0            # + rateLimitWheelSlackDeg
    if ($wu -gt 60.0) { $wu = 60.0 }
    $a = $RAD2DEG * $r.V * [math]::Tan($wu * [math]::PI / 180.0) / $L + $Margin
    $v3.Add($a); $v3t++
    $c = ($r.Omega -gt $a)
    if ($c) { $v3c++ }
    if ($r.V -gt $MinV) {
        if ($r.Omega -ge $KurveDegS) { $kT++; if ($c) { $kC++ } }
        elseif ($r.Omega -le $GeradeDegS) { $gT++; if ($c) { $gC++ } }
    }
}
Write-Output ''
Write-Output '=== KONTROLLE: echter Lenkwinkel (V3) statt Fallback ==='
Write-Output ('{0,7} | {1,8} | {2,8} | {3,8} | {4,11} | {5,11}' -f 'Quelle', 'allowed', 'allowed', 'Clip', 'Gerade', 'Kurve')
Write-Output ('{0,7} | {1,8:N2} | {2,8:N2} | {3,8:N2} | {4,11:N2} | {5,11:N2}' -f `
    'wheel', (P $v3 0.5), (P $v3 0.9), (100.0 * $v3c / [math]::Max(1, $v3t)), `
    $(if ($gT -gt 0) { 100.0 * $gC / $gT } else { [double]::NaN }), `
    $(if ($kT -gt 0) { 100.0 * $kC / $kT } else { [double]::NaN }))
Write-Output ''
Write-Output 'LESART: "Gerade/gebremst" ist ERWUENSCHT (dort sollen die Spitzen weg),'
Write-Output '"Kurve/gebremst" ist der PREIS (dort darf nicht gebremst werden).'


