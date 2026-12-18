# chord_fit3.ps1 - Drei-Parameter-Anpassung der Sehnenrichtungen (B10.53).
#
# Modell (der 0,5*kappa*b-Term ist die bestehende Nachlauf-Korrektur, HeadingBridge.cpp:4072):
#     theta_b = psi + 0,5*kappa*b + delta/b          b = Bands (1/2/3/4/6 m)
# psi  = Fahrtrichung, kappa = Kruemmung (1/m), delta = Fehler des NEUESTEN Fixes quer zur Fahrt (m).
#
# Ein schlechter letzter Fix muss damit nicht verworfen werden: er wird MITGESCHAETZT. Die
# b-Abhaengigkeiten (0,5*b waechst, 1/b faellt) trennen kappa und delta.
#
# Erwartung bei guter Lage: delta ~ 0. Bei einem Multpath-Sprung am Endpunkt: delta springt,
# kappa bleibt. Genau das ist zu pruefen, bevor irgendetwas gebaut wird.
param(
    [string]$Log = '',
    [double[]]$Bands = @(1.0, 2.0, 3.0, 4.0, 6.0),
    [int]$Step = 5,
    [double]$MaxAgeS = 20.0,
    [double]$DeltaLimit = 0.25,   # |delta| darueber = Endpunkt verdaechtig
    [string]$Source = 'auto',     # auto | PH | HR  (HR liefert proj_ctk/pos_sigma/hdop/baseline_dev)
    [string]$Window = '',         # -Window '60;95' -> delta-ZEITREIHE t=60..95 s (TEXT! '60,95' wuerde
                                  #   als deutsche Zahl 60,95 = EIN Element geparst - dieselbe Falle wie -BandList)
    [switch]$SelfTest,
    [switch]$ShowM                # Pseudoinverse als C-Initializer ausgeben (Firmware-Spiegel)
)
$ErrorActionPreference = 'Stop'

$ScriptDir = $PSScriptRoot
if (-not $ScriptDir) { $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path }

# ---------------------------------------------------------------- Laden ---------
# Zwei Quellen:
#   * alte serielle Dumps: KEINE Zeilenumbrueche, die Datensaetze trennt der LITERALE Text
#     '<\r><\n>'; die PH-Zeile hat dort 25 Felder (t, lat, lon, v, wheel, ... in dieser Folge)
#   * neue Logs (CRLF) mit HR-Kopfdatei -> HrLog.ps1 (benannte Spalten, u.a. yr_raw)
function LoadLog([string]$path, [string]$want) {
    $txt = [IO.File]::ReadAllText($path)
    $norm = $txt.Replace('<\r><\n>', "`n")
    $norm = $norm.Replace("`r`n", "`n")
    $lines = $norm.Split("`n")
    $hasPh = $false; $hasHr = $false
    foreach ($ln in $lines) {
        if ($ln.StartsWith('PH,')) { $hasPh = $true }
        elseif ($ln.StartsWith('HR,')) { $hasHr = $true }
        if ($hasPh -and $hasHr) { break }
    }
    # Quelle waehlen: 'HR' liefert ZUSAETZLICH proj_ctk / pos_sigma / hdop / baseline_dev
    $useHr = ($want -eq 'HR') -or (($want -ne 'PH') -and $hasHr -and -not $hasPh)
    $t = New-Object System.Collections.Generic.List[double]
    $la = New-Object System.Collections.Generic.List[double]
    $lo = New-Object System.Collections.Generic.List[double]
    $v = New-Object System.Collections.Generic.List[double]
    $wh = New-Object System.Collections.Generic.List[double]
    $sg = New-Object System.Collections.Generic.List[double]
    $ctk = New-Object System.Collections.Generic.List[double]
    $hdp = New-Object System.Collections.Generic.List[double]
    $bdev = New-Object System.Collections.Generic.List[double]
    if ($hasHr -or $hasPh) {
        $tag = 'PH,'; $iSig = 17; $iCtk = -1; $iHdp = -1; $iBdev = -1
        if ($useHr -and $hasHr) {
            # HR-Spalten (Reihenfolge = HR_HDR.current.txt, Wertindex = Spaltennummer - 1):
            #   18 proj_ctk_m, 26 baseline_dev_pct, 41 pos_sigma_m, 58 hdop
            $tag = 'HR,'; $iSig = 40; $iCtk = 17; $iHdp = 57; $iBdev = 25
        }
        foreach ($ln in $lines) {
            if (-not $ln.StartsWith($tag)) { continue }
            $a = $ln.Substring($tag.Length).Split(',')
            if ($a.Count -lt 5) { continue }
            [double]$x = 0
            if (-not [double]::TryParse($a[0], [ref]$x)) { continue }
            $t.Add($x)
            $la.Add([double]$a[1]); $lo.Add([double]$a[2])
            $v.Add([double]$a[3]); $wh.Add([double]$a[4])
            $sg.Add($(if ($a.Count -gt $iSig) { [double]$a[$iSig] } else { [double]::NaN }))
            if ($iCtk -ge 0) { $ctk.Add($(if ($a.Count -gt $iCtk) { [double]$a[$iCtk] } else { [double]::NaN })) }
            if ($iHdp -ge 0) { $hdp.Add($(if ($a.Count -gt $iHdp) { [double]$a[$iHdp] } else { [double]::NaN })) }
            if ($iBdev -ge 0) { $bdev.Add($(if ($a.Count -gt $iBdev) { [double]$a[$iBdev] } else { [double]::NaN })) }
        }
        return [pscustomobject]@{ Src = $tag.TrimEnd(','); T = $t; Lat = $la; Lon = $lo; V = $v
                                  Wheel = $wh; Sig = $sg; Ctk = $ctk; Hdop = $hdp; Bdev = $bdev }
    }
    # neuer Log (CRLF) mit HR-Kopfdatei -> HrLog.ps1 (benannte Spalten)
    . (Join-Path $ScriptDir 'HrLog.ps1')
    $d = Read-HrLog (Resolve-Path $path).Path
    for ($i = 0; $i -lt $d.n; $i++) {
        $t.Add([double]$d.t[$i]); $la.Add([double]$d.pub_lat[$i]); $lo.Add([double]$d.pub_lon[$i])
        $v.Add([double]$d.v_mps[$i]); $wh.Add([double]$d.wheel_deg[$i])
        $sg.Add($(if ($null -ne $d.pos_sigma_m) { [double]$d.pos_sigma_m[$i] } else { [double]::NaN }))
        $ctk.Add($(if ($null -ne $d.proj_ctk_m) { [double]$d.proj_ctk_m[$i] } else { [double]::NaN }))
        $hdp.Add($(if ($null -ne $d.hdop) { [double]$d.hdop[$i] } else { [double]::NaN }))
        $bdev.Add($(if ($null -ne $d.baseline_dev_pct) { [double]$d.baseline_dev_pct[$i] } else { [double]::NaN }))
    }
    return [pscustomobject]@{ Src = 'HR'; T = $t; Lat = $la; Lon = $lo; V = $v
                              Wheel = $wh; Sig = $sg; Ctk = $ctk; Hdop = $hdp; Bdev = $bdev }
}

if (-not $Log) {
    $cand = Get-ChildItem -Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path))) -File -Filter '*.txt' |
            Where-Object { $_.Name -match '2026-10-11' } | Select-Object -First 1
    if ($cand) { $Log = $cand.FullName }
}
$src = LoadLog $Log $Source
$n = $src.T.Count
if ($n -lt 100) { "ZU WENIG FRAMES ($n) in $Log"; return }
$age0 = ($src.T[$n - 1] - $src.T[0]) / 1000.0

# 3x3-Pseudoinverse EINMAL (die Sehnenlaengen stehen fest, die Gewichte sind konstant):
# Gewicht w_b = b^2 (Richtungsrauschen 2 cm/b, gemeinsamer Faktor faellt heraus).
[double]$a11 = 0; [double]$a12 = 0; [double]$a13 = 0
[double]$a22 = 0; [double]$a23 = 0; [double]$a33 = 0
$F = @()
foreach ($b in $Bands) {
    [double]$w = $b * $b
    $f1 = 1.0; $f2 = 0.5 * $b; $f3 = 1.0 / $b
    $F += , @($f1, $f2, $f3, $w)
    $a11 += $w * $f1 * $f1; $a12 += $w * $f1 * $f2; $a13 += $w * $f1 * $f3
    $a22 += $w * $f2 * $f2; $a23 += $w * $f2 * $f3; $a33 += $w * $f3 * $f3
}
$D = $a11 * ($a22 * $a33 - $a23 * $a23) - $a12 * ($a12 * $a33 - $a23 * $a13) + $a13 * ($a12 * $a23 - $a22 * $a13)
[double]$i11 = ($a22 * $a33 - $a23 * $a23) / $D
[double]$i12 = -($a12 * $a33 - $a23 * $a13) / $D
[double]$i13 = ($a12 * $a23 - $a22 * $a13) / $D
[double]$i22 = ($a11 * $a33 - $a13 * $a13) / $D
[double]$i23 = -($a11 * $a23 - $a12 * $a13) / $D
[double]$i33 = ($a11 * $a22 - $a12 * $a12) / $D
# M = Inv * (A^T W) -> M[Zeile][k]
$Mk = [double[]]::new($Bands.Count)
$Md = [double[]]::new($Bands.Count)
$Mp = [double[]]::new($Bands.Count)
for ($k = 0; $k -lt $Bands.Count; $k++) {
    $f1 = $F[$k][0]; $f2 = $F[$k][1]; $f3 = $F[$k][2]; $w = $F[$k][3]
    $Mk[$k] = $w * ($i12 * $f1 + $i22 * $f2 + $i23 * $f3)
    $Md[$k] = $w * ($i13 * $f1 + $i23 * $f2 + $i33 * $f3)
    $Mp[$k] = $w * ($i11 * $f1 + $i12 * $f2 + $i13 * $f3)
    # theta kommt in GRAD herein -> auf rad skalieren, damit kappa in 1/m und delta in m faellt
    $Mk[$k] = $Mk[$k] * 0.0174532925
    $Md[$k] = $Md[$k] * 0.0174532925
    $Mp[$k] = $Mp[$k] * 0.0174532925
}

# ------------------------------------------------------------ Geometrie ---------
$pN = [double[]]::new($n); $pE = [double[]]::new($n); $pS = [double[]]::new($n)
$la0 = $src.Lat[0] * 0.0174532925
[double]$acc = 0.0
for ($i = 0; $i -lt $n; $i++) {
    $pN[$i] = ($src.Lat[$i] - $src.Lat[0]) * 111320.0
    $pE[$i] = ($src.Lon[$i] - $src.Lon[0]) * 111320.0 * [math]::Cos($la0)
    if ($i -gt 0) {
        $dn = $pN[$i] - $pN[$i - 1]; $de = $pE[$i] - $pE[$i - 1]
        $acc += [math]::Sqrt($dn * $dn + $de * $de)
    }
    $pS[$i] = $acc
}
# groesster Index k mit pS[k] <= ziel
function IndexAt([double]$ziel, [int]$hi) {
    $lo = 0; $h = $hi
    while ($lo -lt $h) {
        $mid = [int](($lo + $h + 1) / 2)
        if ($pS[$mid] -le $ziel) { $lo = $mid } else { $h = $mid - 1 }
    }
    return $lo
}
function Wrap180([double]$x) {
    while ($x -gt 180.0) { $x -= 360.0 }
    while ($x -le -180.0) { $x += 360.0 }
    return $x
}
$pct = { param($x, $q) if ($x.Count -eq 0) { [double]::NaN } else { $x[[int][math]::Floor($q * ($x.Count - 1))] } }

# --------------------------------------------------------------- Selbsttest -----
# Synthetische Sehnen mit bekanntem kappa und delta: der Fit MUSS sie zurueckliefern.
if ($ShowM) {
    $ic = [Globalization.CultureInfo]::InvariantCulture
    $f1 = { param($x) [string]::Format($ic, '{0:0.0}f', $x) }
    $f6 = { param($x) [string]::Format($ic, '{0:0.000000}f', $x) }
    "// Pseudoinverse der Sehnenausgleichung - erzeugt von tools/analysis/chord_fit3.ps1 -ShowM."
    "// Gewichte w = b^2 (Richtungsrauschen 2 cm/b), theta in GRAD; Ergebnis kappa in 1/m,"
    "// delta in m, psi in rad. Selbsttest: -SelfTest prueft die Rueckgewinnung."
    "static const float kMB[5]   = { " + (($Bands | ForEach-Object { & $f1 $_ }) -join ', ') + " };"
    "static const float kMPsi[5] = { " + (($Mp | ForEach-Object { & $f6 $_ }) -join ', ') + " };"
    "static const float kMKap[5] = { " + (($Mk | ForEach-Object { & $f6 $_ }) -join ', ') + " };"
    "static const float kMDel[5] = { " + (($Md | ForEach-Object { & $f6 $_ }) -join ', ') + " };"
    return
}
if ($SelfTest) {
    [double]$kt = 0.02      # 1/m
    [double]$dt = 0.07      # m
    [double]$ps = 37.0      # Grad
    $th = [double[]]::new($Bands.Count)
    for ($k = 0; $k -lt $Bands.Count; $k++) {
        $th[$k] = $ps + (0.5 * $kt * $Bands[$k] + $dt / $Bands[$k]) * 57.2957795
    }
    $ref = $th[$Bands.Count - 1]
    for ($k = 0; $k -lt $Bands.Count; $k++) { $th[$k] = Wrap180 ($th[$k] - $ref) }
    [double]$kr = 0.0; [double]$dr = 0.0; [double]$pr = 0.0
    for ($k = 0; $k -lt $Bands.Count; $k++) { $kr += $Mk[$k] * $th[$k]; $dr += $Md[$k] * $th[$k]; $pr += $Mp[$k] * $th[$k] }
    "Selbsttest: kappa {0:N5} 1/m (soll {1:N5})   delta {2:N5} m (soll {3:N5})   psi-rel {4:N4} rad" -f $kr, $kt, $dr, $dt, $pr
    return
}

# ------------------------------------------------------------------ Fit ---------
"=== {0}" -f (Split-Path -Leaf $Log)
"    Quelle {0}, {1} Frames, {2:N0} s, jeder {3}., Sehnen {4} m, |delta|-Grenze {5} m" -f `
    $src.Src, $n, $age0, $Step, ($Bands -join '/'), $DeltaLimit

# ------------------------------------------------------- delta-ZEITREIHE ---------
# -Window t0,t1 : derselbe Fit, aber Frame fuer Frame ausgegeben. Die Bandstatistik
# darunter beantwortet "wie oft", diese Reihe beantwortet "wie lange zusammenhaengend"
# - der Unterschied zwischen einem Plateau (echter Versatz) und Spitzen (Uebergaenge).
if ($Window.Trim().Length -gt 0) {
    $wparts = @($Window.Split([char[]]@(';', ',')) | Where-Object { $_.Trim().Length -gt 0 })
    if ($wparts.Count -ne 2) { throw "-Window braucht zwei Werte als TEXT, z.B. -Window '60;95' (bekommen: '$Window')" }
    $w0 = [double]::Parse($wparts[0].Trim(), [Globalization.CultureInfo]::InvariantCulture)
    $w1 = [double]::Parse($wparts[1].Trim(), [Globalization.CultureInfo]::InvariantCulture)
    "    ZEITREIHE {0:N1}..{1:N1} s (jeder Frame, |delta| > {2} m markiert mit *)" -f $w0, $w1, $DeltaLimit
    "      t[s]    v   delta[m]  omega[d/s]  resid[Grad]  kappa[1/m]   proj_ctk  posSig  hdop  Schritt[m]"
    [double]$prevN = 0; [double]$prevE = 0; $havePrev = $false; [double]$prevTs = -1.0
    $nOverRun = 0; $runStart = -1.0; $runMax = 0.0
    $runs = New-Object System.Collections.Generic.List[string]
    for ($i = 60; $i -lt $n; $i++) {
        $ts = $src.T[$i] / 1000.0
        if ($havePrev -and $ts -lt ($prevTs - 1.0)) {
            # t_ms startet beim Reboot neu: Sitzungsgrenze sichtbar machen, Lauf schliessen
            if ($nOverRun -gt 0) { $runs.Add(("{0:N1}-{1:N1}s ({2} Frames, max {3:N2} m, Sitzungsende)" -f $runStart, $prevTs, $nOverRun, $runMax)); $nOverRun = 0 }
            "   --- Sitzungswechsel: t {0:N1} -> {1:N1} s (Reboot) ---" -f $prevTs, $ts
            $havePrev = $false
        }
        $prevTs = $ts
        if ($ts -lt $w0) { continue }
        if ($ts -gt $w1) { break }
        $stepm = [double]::NaN
        if ($havePrev) { $dn = $pN[$i] - $prevN; $de = $pE[$i] - $prevE; $stepm = [math]::Sqrt($dn * $dn + $de * $de) }
        $prevN = $pN[$i]; $prevE = $pE[$i]; $havePrev = $true
        # Sehnen bilden (wie im Band-Durchlauf)
        $th = [double[]]::new($Bands.Count)
        $ok = $true
        for ($k = 0; $k -lt $Bands.Count; $k++) {
            $k2 = IndexAt ($pS[$i] - $Bands[$k]) $i
            if (($pS[$i] - $pS[$k2]) -lt $Bands[$k]) { $ok = $false; break }
            if (($src.T[$i] - $src.T[$k2]) -gt ($MaxAgeS * 1000)) { $ok = $false; break }
            $dnn = $pN[$i] - $pN[$k2]; $dee = $pE[$i] - $pE[$k2]
            if ([math]::Abs($dnn) -lt 0.01 -and [math]::Abs($dee) -lt 0.01) { $ok = $false; break }
            $th[$k] = [math]::Atan2($dee, $dnn) * 57.2957795
        }
        if (-not $ok) {
            "   {0,6:N1} {1,5:N1}   -      (keine 5 Sehnen / zu alt)" -f $ts, $src.V[$i]
            continue
        }
        $ref = $th[$Bands.Count - 1]
        for ($k = 0; $k -lt $Bands.Count; $k++) { $th[$k] = Wrap180 ($th[$k] - $ref) }
        [double]$k2s = 0.0; [double]$ds = 0.0; [double]$ps2 = 0.0
        for ($k = 0; $k -lt $Bands.Count; $k++) {
            $k2s += $Mk[$k] * $th[$k]; $ds += $Md[$k] * $th[$k]; $ps2 += $Mp[$k] * $th[$k]
        }
        [double]$ss = 0.0
        for ($k = 0; $k -lt $Bands.Count; $k++) {
            $pred = ($ps2 + 0.5 * $k2s * $Bands[$k] + $ds / $Bands[$k]) * 57.2957795
            $r = $th[$k] - $pred; $ss += $r * $r
        }
        $omg = $k2s * $src.V[$i] * 57.2957795
        $rsd = [math]::Sqrt($ss / $Bands.Count)
        $ctkv = if ($null -ne $src.Ctk -and $src.Ctk.Count -gt $i) { $src.Ctk[$i] } else { [double]::NaN }
        $sigv = if ($null -ne $src.Sig -and $src.Sig.Count -gt $i) { $src.Sig[$i] } else { [double]::NaN }
        $hdpv = if ($null -ne $src.Hdp -and $src.Hdp.Count -gt $i) { $src.Hdp[$i] } else { [double]::NaN }
        $mark = if ([math]::Abs($ds) -gt $DeltaLimit) { '*' } else { ' ' }
        "   {0,6:N1} {1,5:N1} {2,9:N3}{3} {4,10:N2} {5,11:N2} {6,10:N4} {7,9:N3} {8,6:N1} {9,5:N1} {10,9:N2}" -f `
            $ts, $src.V[$i], $ds, $mark, $omg, $rsd, $k2s, $ctkv, $sigv, $hdpv, $stepm
        if ([math]::Abs($ds) -gt $DeltaLimit) {
            if ($nOverRun -eq 0) { $runStart = $ts; $runMax = 0.0 }
            $nOverRun++
            if ([math]::Abs($ds) -gt $runMax) { $runMax = [math]::Abs($ds) }
        } elseif ($nOverRun -gt 0) {
            $runs.Add(("{0:N1}-{1:N1}s ({2} Frames, max {3:N2} m)" -f $runStart, $ts, $nOverRun, $runMax))
            $nOverRun = 0
        }
    }
    if ($nOverRun -gt 0) { $runs.Add(("{0:N1}-{1:N1}s ({2} Frames, max {3:N2} m)" -f $runStart, $w1, $nOverRun, $runMax)) }
    if ($runs.Count -gt 0) { "    ZUSAMMENHAENGENDE Phasen ueber der Grenze: " + ($runs -join '; ') }
    else { "    keine Phase ueber der Grenze im Fenster" }
    ""
}

"    Band        n    omega p50   p90   max|   delta p50  p90   max|  ueber Grenze  |paar-fit|   v p50  Resid p90"
foreach ($band in @(@('v < 0,6  ', 0.05, 0.6), @('0,6-1,5  ', 0.6, 1.5), @('v >= 1,5 ', 1.5, 99.0))) {
    $om = New-Object System.Collections.Generic.List[double]
    $dl = New-Object System.Collections.Generic.List[double]
    $ad = New-Object System.Collections.Generic.List[double]
    $vv = New-Object System.Collections.Generic.List[double]
    $rs = New-Object System.Collections.Generic.List[double]
    $nOver = 0
    $nSigValid = 0; $nResBad = 0; $nResBadSigOk = 0; $nSigBad = 0; $nSigBadResOk = 0
    $nOkSig = 0; $nOkCtk = 0; $nOkHdp = 0; $nOkBdev = 0; $nOkAll = 0
    for ($i = 60; $i -lt $n - 1; $i += $Step) {
        $spd = $src.V[$i]
        if ($spd -lt $band[1] -or $spd -ge $band[2]) { continue }
        # alle Sehnen muessen vorhanden sein
        $th = [double[]]::new($Bands.Count)
        $ok = $true
        for ($k = 0; $k -lt $Bands.Count; $k++) {
            $k2 = IndexAt ($pS[$i] - $Bands[$k]) $i
            if (($pS[$i] - $pS[$k2]) -lt $Bands[$k]) { $ok = $false; break }
            if (($src.T[$i] - $src.T[$k2]) -gt ($MaxAgeS * 1000)) { $ok = $false; break }
            $dnn = $pN[$i] - $pN[$k2]; $dee = $pE[$i] - $pE[$k2]
            if ([math]::Abs($dnn) -lt 0.01 -and [math]::Abs($dee) -lt 0.01) { $ok = $false; break }
            $th[$k] = [math]::Atan2($dee, $dnn) * 57.2957795
        }
        if (-not $ok) { continue }
        # auf die laengste Sehne beziehen -> keine 180-Grad-Sprünge im Satz
        $ref = $th[$Bands.Count - 1]
        for ($k = 0; $k -lt $Bands.Count; $k++) { $th[$k] = Wrap180 ($th[$k] - $ref) }
        [double]$k2s = 0.0; [double]$ds = 0.0; [double]$ps2 = 0.0
        for ($k = 0; $k -lt $Bands.Count; $k++) {
            $k2s += $Mk[$k] * $th[$k]; $ds += $Md[$k] * $th[$k]; $ps2 += $Mp[$k] * $th[$k]
        }
        # Residuen: wie gut passen die 5 Sehnen ueberhaupt zum Modell? (Rausch-Erwartung
        # waere ~2 cm/b, also 0,2...1,1 Grad). Grosse Residuen = die Positionen selbst sind schlecht.
        [double]$ss = 0.0
        for ($k = 0; $k -lt $Bands.Count; $k++) {
            $pred = ($ps2 + 0.5 * $k2s * $Bands[$k] + $ds / $Bands[$k]) * 57.2957795
            $r = $th[$k] - $pred
            $ss += $r * $r
        }
        $om.Add($k2s * $spd * 57.2957795)
        $dl.Add($ds)
        $vv.Add($spd)
        $rs.Add([math]::Sqrt($ss / $Bands.Count))
        # Vergleich mit den VORHANDENEN Qualitaetsgroessen (Audit: brauchen wir eine neue Spalte?)
        [double]$sigv = [double]::NaN; [double]$ctkv = [double]::NaN
        [double]$hdpv = [double]::NaN; [double]$bdv = [double]::NaN
        if ($null -ne $src.Sig  -and $src.Sig.Count  -gt $i) { $sigv = $src.Sig[$i] }
        if ($null -ne $src.Ctk  -and $src.Ctk.Count  -gt $i) { $ctkv = $src.Ctk[$i] }
        if ($null -ne $src.Hdop -and $src.Hdop.Count -gt $i) { $hdpv = $src.Hdop[$i] }
        if ($null -ne $src.Bdev -and $src.Bdev.Count -gt $i) { $bdv  = $src.Bdev[$i] }
        if (-not [double]::IsNaN($sigv)) {
            $nSigValid++
            $residNow = [math]::Sqrt($ss / $Bands.Count)
            if ($residNow -gt 3.0) {
                $nResBad++
                $okSig  = ($sigv -le 2.0)
                $okCtk  = ([double]::IsNaN($ctkv) -or ([math]::Abs($ctkv) -le 0.05))
                $okHdp  = ([double]::IsNaN($hdpv) -or ($hdpv -le 3.0))
                $okBdev = ([double]::IsNaN($bdv)  -or ([math]::Abs($bdv) -le 3.0))
                if ($okSig)  { $nOkSig++ }
                if ($okCtk)  { $nOkCtk++ }
                if ($okHdp)  { $nOkHdp++ }
                if ($okBdev) { $nOkBdev++ }
                if ($okSig -and $okCtk -and $okHdp -and $okBdev) { $nOkAll++ }
            }
            if ($sigv -gt 5.0) { $nSigBad++; if (-not ($residNow -gt 3.0)) { $nSigBadResOk++ } }
        }
        if ([math]::Abs($ds) -gt $DeltaLimit) { $nOver++ }
        # Vergleich: eine Rate aus dem Paar (erste, letzte Sehne)
        $kap = 2.0 * (($th[0] - $th[$Bands.Count - 1]) * 0.0174532925) / ($Bands[$Bands.Count - 1] - $Bands[0])
        $ad.Add([math]::Abs(($kap * $spd * 57.2957795) - ($k2s * $spd * 57.2957795)))
    }
    if ($om.Count -lt 15) { "    {0} {1,4}   zu wenige Frames" -f $band[0], $om.Count; continue }
    $so = @($om | Sort-Object)                                   # sortiert! (p50 aus unsortiert war falsch)
    $sl = @($dl | Sort-Object)
    $ao = @($om | ForEach-Object { [math]::Abs($_) } | Sort-Object)
    $adl = @($dl | ForEach-Object { [math]::Abs($_) } | Sort-Object)
    $aad = @($ad | Sort-Object)
    $ars = @($rs | Sort-Object)
    $sv = @($vv | Sort-Object)
    "    {0} {1,4}   {2,6} {3,6} {4,6}    {5,7} {6,6} {7,6}   {8,5} ({9,4}%)   {10,7}   {11,5}   {12,5}" -f `
        $band[0], $om.Count, [math]::Round((& $pct $so 0.5), 2), [math]::Round((& $pct $ao 0.9), 2), `
        [math]::Round($ao[-1], 2), [math]::Round((& $pct $sl 0.5), 3), [math]::Round((& $pct $adl 0.9), 3), `
        [math]::Round($adl[-1], 3), $nOver, [math]::Round(100.0 * $nOver / $om.Count, 1), `
        [math]::Round((& $pct $aad 0.9), 2), [math]::Round((& $pct $sv 0.5), 2), [math]::Round((& $pct $ars 0.9), 2)
    if ($nSigValid -gt 20) {
        "        -> Residuum > 3 Grad: {0,4} | davon unauffaellig: posSigma<=2cm {1,4} | proj_ctk<=5cm {2,4} | hdop<=3 {3,4} | baseline_dev<=3% {4,4} || ALLE VIER {5,4} ({6,5}%)" -f `
            $nResBad, $nOkSig, $nOkCtk, $nOkHdp, $nOkBdev, $nOkAll, [math]::Round(100.0 * $nOkAll / [Math]::Max(1, $nResBad), 1)
        "        -> posSigma > 5 cm: {0,4} Frames, davon Residuum ok: {1,4} ({2,5}%)" -f `
            $nSigBad, $nSigBadResOk, [math]::Round(100.0 * $nSigBadResOk / [Math]::Max(1, $nSigBad), 1)
    }
}

