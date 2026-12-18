param([string]$Match = '6-26', [int]$Top = 10, [double]$Big = 0.5)
# Diagnose-Trap: meldet die fehlerhafte Skriptzeile statt nur "List kann nicht in String".
trap { 'TRAP-LINE: ' + $_.InvocationInfo.ScriptLineNumber + ' :: ' + (($_.Exception.Message -replace "\r?\n", ' ')); exit 9 }
# =================================================================================
# _jumps.ps1 - SPRUNG-DIAGNOSE (2026-10-05). Trennt drei Ursachen eines "AOG-Sprungs":
#   (a) HEADING-Sprung  -> die gesendete Position wird ueber den Heading projiziert,
#       also verschiebt psi/att den Punkt QUER zur Fahrt um ~ offset * dpsi
#       (180-Grad-Flip = 2 * Antennenabstand!). Test: |quer| ~ |pub| und Kopplung an dPsi.
#   (b) ROLL-Sprung     -> nur wenn die Projektion/Lage daran haengt (Verdacht pruefen).
#   (c) ECHTER Positionssprung -> roher Fix-Sprung (lat/lon) selbst springt.
# Spalten (Namen, nicht Nummern): lat/lon = ROHE Empfaengerposition, pub_lat/pub_lon =
# was AOG bekommt, pub_step/raw_step = gemeldete Schritte, proj_ctk_m = Querversatz.
# Schlanker Leser (nur diese Spalten) -> Sekunden statt Timeout.
# =================================================================================
$mm = 111320.0; $R2D = 180.0 / [math]::PI
$use = @('t_ms', 'lat', 'lon', 'v_mps', 'cog_deg', 'att_hdg_deg', 'roll_deg', 'psi_deg', 'raw_step', 'pub_step', 'publim', 'pub_lat', 'pub_lon', 'nmea_dif', 'pos_age_ms', 'proj_ctk_m', 'src', 'state')
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s, $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function W180([double]$a) { $a = $a % 360.0; if ($a -gt 180.0) { $a -= 360.0 }; if ($a -lt -180.0) { $a += 360.0 }; return $a }
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-05*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName); $hdr = $null
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($l in ($txt -split '<\\r><\\n>')) {
        if ($l.StartsWith('HR_HDR,')) { $hdr = $l.Split(','); continue }
        if ($l.StartsWith('HR,')) { $rows.Add($l.Split(',')) }
    }
    if ($null -eq $hdr) { "$($f.Name): no HR_HDR"; continue }
    $ix = @{}; for ($c = 1; $c -lt $hdr.Count; $c++) { $ix[$hdr[$c].Trim()] = $c }
    $g = @{}; foreach ($nm in $use) { $g[$nm] = $ix[$nm] }
    $maxRaw = 0.0; $maxPub = 0.0; $nP05 = 0; $nP10 = 0; $nLim = 0; $nNmea = 0
    $nPbig = 0; $nPbigHead = 0; $nHeadJump = 0; $nAttJump = 0; $nRollJump = 0; $sumCrossRat = 0.0
    $dtSum = 0.0; $dtN = 0
    $nb = 0
    $pbArr = New-Object double[] $rows.Count
    $pbIdx = New-Object int[] $rows.Count
    $p0 = $null
    for ($i = 0; $i -lt $rows.Count; $i++) {
        $r = $rows[$i]; if ($r.Count -ne $hdr.Count) { continue }
        $t = Num $r[$g['t_ms']]; $la = Num $r[$g['lat']]; $lo = Num $r[$g['lon']]
        $pla = Num $r[$g['pub_lat']]; $plo = Num $r[$g['pub_lon']]
        $cs = Num $r[$g['cog_deg']]; $at = Num $r[$g['att_hdg_deg']]; $ro = Num $r[$g['roll_deg']]; $ps = Num $r[$g['psi_deg']]
        $psb = Num $r[$g['pub_step']]; $rsb = Num $r[$g['raw_step']]; $lim = Num $r[$g['publim']]; $nd = Num $r[$g['nmea_dif']]
        if ($lim -ge 0.5) { $nLim++ }
        if (($nd -eq $nd) -and ([math]::Abs($nd) -gt 0.3)) { $nNmea++ }
        if (($rsb -eq $rsb) -and ([math]::Abs($rsb) -gt $maxRaw)) { $maxRaw = [math]::Abs($rsb) }
        if (($psb -eq $psb) -and ([math]::Abs($psb) -gt $maxPub)) { $maxPub = [math]::Abs($psb) }
        if (($psb -eq $psb) -and ([math]::Abs($psb) -gt 0.5)) { $nP05++ }
        if (($psb -eq $psb) -and ([math]::Abs($psb) -gt 1.0)) { $nP10++ }
        if ($null -ne $p0) {
            if ($la -eq $la -and $p0.la -eq $p0.la -and $t -eq $t -and $p0.t -eq $p0.t) {
                $dt = $t - $p0.t; if ([math]::Abs($dt) -gt 5.0) { $dt = $dt / 1000.0 }
                if ($dt -gt 0.001 -and $dt -lt 2.0) {
                    $dtSum += $dt; $dtN++
                    $cl = [math]::Cos($la * [math]::PI / 180.0)
                    $dNe = ($lo - $p0.lo) * $mm * $cl; $dNr = ($la - $p0.la) * $mm
                    $raw = [math]::Sqrt($dNe * $dNe + $dNr * $dNr)
                    $dPe = ($plo - $p0.plo) * $mm * $cl; $dPr = ($pla - $p0.pla) * $mm
                    $pub = [math]::Sqrt($dPe * $dPe + $dPr * $dPr)
                    $crs = $cs
                    if ($crs -ne $crs) { if ($raw -gt 0.05) { $crs = (([math]::Atan2($dNe, $dNr) * $R2D) + 360.0) % 360.0 } else { $crs = [double]::NaN } }
                    $cross = [double]::NaN
                    if ($crs -eq $crs) { $rad = $crs / $R2D; $cross = $dPe * [math]::Cos($rad) - $dPr * [math]::Sin($rad) }
                    $dat = [double]::NaN; $dps = [double]::NaN; $dro = [double]::NaN
                    if ($at -eq $at -and $p0.at -eq $p0.at) { $dat = W180 ($at - $p0.at) }
                    if ($ps -eq $ps -and $p0.ps -eq $p0.ps) { $dps = W180 ($ps - $p0.ps) }
                    if ($ro -eq $ro -and $p0.ro -eq $ro) { $dro = W180 ($ro - $p0.ro) }
                    if ([math]::Abs($dat) -gt 5.0) { $nAttJump++ }
                    if ([math]::Abs($dps) -gt 5.0) { $nHeadJump++ }
                    if ([math]::Abs($dro) -gt 5.0) { $nRollJump++ }
                    if ($psb -eq $psb -and $psb -gt $Big) {
                        $pub = $psb
                        $nPbig++
                        if ([math]::Abs($dps) -gt 5.0 -or [math]::Abs($dat) -gt 5.0) { $nPbigHead++ }
                        if ($pub -gt 0.0 -and $cross -eq $cross) { $sumCrossRat += [math]::Abs($cross) / $pub }
                    }
                    $pbArr[$nb] = $pub; $pbIdx[$nb] = $i; $nb++
                }
            }
        }
        $p0 = [pscustomobject]@{ t = $t; la = $la; lo = $lo; pla = $pla; plo = $plo; at = $at; ro = $ro; ps = $ps }
    }
    $used = New-Object bool[] $rows.Count
    $selI = @()
    $show = $Top; if ($show -gt $nb) { $show = $nb }
    for ($r2 = 0; $r2 -lt $show; $r2++) {
        $best = -1; $bv = -1.0
        for ($k2 = 0; $k2 -lt $nb; $k2++) {
            if ($used[$k2]) { continue }
            if ($pbArr[$k2] -gt $bv) { $bv = $pbArr[$k2]; $best = $k2 }
        }
        if ($best -lt 0) { break }
        $used[$best] = $true
        $selI += $pbIdx[$best]
    }
    ''; '================ {0}  (rows={1})' -f $f.Name, $rows.Count
    '   max |raw_step| {0,6:N2}   max |pub_step| {1,6:N2}   pub>0,5: {2}   pub>1,0: {3}   publim: {4}   |nmea_dif|>0,3: {5}   dT {6:N0} ms' -f $maxRaw, $maxPub, $nP05, $nP10, $nLim, $nNmea, (1000.0 * $dtSum / [math]::Max(1, $dtN))
    '   |dPsi|>5 Grad: {0}   |dAtt|>5 Grad: {1}   |dRoll|>5 Grad: {2}' -f $nHeadJump, $nAttJump, $nRollJump
    '   pub>0,5 m in {0} Frames, davon mit Heading-/Att-Sprung: {1} ({2:N0}%), mittleres |quer|/|pub| {3:N2}' -f $nPbig, $nPbigHead, (100.0 * $nPbigHead / [math]::Max(1, $nPbig)), ($sumCrossRat / [math]::Max(1, $nPbig))
    '   {0,4} {1,7} {2,6} {3,6} {4,7} {5,7} {6,7} {7,7} {8,9} {9}' -f 'i', 'dT ms', 'roh', 'pub', 'quer', 'dAtt', 'dPsi', 'dRoll', 'implOff', 'src'
    foreach ($i in $selI) {
        $r = $rows[$i]; $rk = $rows[$i - 1]
        $t = Num $r[$g['t_ms']]; $t0 = Num $rk[$g['t_ms']]
        $la = Num $r[$g['lat']]; $lo = Num $r[$g['lon']]; $pla = Num $r[$g['pub_lat']]; $plo = Num $r[$g['pub_lon']]
        $la0 = Num $rk[$g['lat']]; $lo0 = Num $rk[$g['lon']]; $pla0 = Num $rk[$g['pub_lat']]; $plo0 = Num $rk[$g['pub_lon']]
        $cs = Num $r[$g['cog_deg']]; $at = Num $r[$g['att_hdg_deg']]; $at0 = Num $rk[$g['att_hdg_deg']]
        $ps = Num $r[$g['psi_deg']]; $ps0 = Num $rk[$g['psi_deg']]; $ro = Num $r[$g['roll_deg']]; $ro0 = Num $rk[$g['roll_deg']]
        $cl = [math]::Cos($la * [math]::PI / 180.0)
        $raw = [math]::Sqrt((($lo - $lo0) * $mm * $cl) * (($lo - $lo0) * $mm * $cl) + (($la - $la0) * $mm) * (($la - $la0) * $mm))
        $dPe = ($plo - $plo0) * $mm * $cl; $dPr = ($pla - $pla0) * $mm
        $pub = [math]::Sqrt($dPe * $dPe + $dPr * $dPr)
        $crs = $cs; if ($crs -ne $crs) { $crs = (([math]::Atan2($dPe, $dPr) * $R2D) + 360.0) % 360.0 }
        $rad = $crs / $R2D
        $cross = $dPe * [math]::Cos($rad) - $dPr * [math]::Sin($rad)
        $dps = 0.0; if ($ps -eq $ps -and $ps0 -eq $ps0) { $dps = W180 ($ps - $ps0) }
        $off = [double]::NaN
        if ([math]::Abs($dps) -gt 0.1) { $off = [math]::Abs($cross) / (2.0 * [math]::Abs([math]::Sin($dps / 2.0 / $R2D))) }
        '   {0,4} {1,7:N0} {2,6:N2} {3,6:N2} {4,7:N2} {5,7:N1} {6,7:N1} {7,7:N1} {8,9:N2} {9}' -f $i, ($t - $t0), $raw, $pub, $cross, (W180 ($at - $at0)), $dps, (W180 ($ro - $ro0)), $off, $r[$g['src']]
    }
}

