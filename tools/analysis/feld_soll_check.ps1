param(
    [string]$Ist  = '2026-11-08 Knicklenker 0 Hof 2 vr vermischt.txt',
    [string]$Soll = 'sim_soll_log1.txt',
    [int]$BucketS = 10
)
# =============================================================================
# Feldlauf SOLL/IST gegen die fuenf Abnahmekriterien (70_feldprobe.md 10.3).
#
#   IST  = der echte Feld-Log (was die Maschine geliefert hat)
#   SOLL = derselbe Log durch den Sim mit der richtigen Konfiguration
#          (SIM_VEH_TYPE=2 SIM_WHEELBASE=0.92 SIM_MAX_STEER=75
#           SIM_BASE_REF_M=0.85 SIM_DUAL_OFFSET=88 SIM_ANT_PIVOT=0.41)
#
# Damit ist vor der naechsten Fahrt sichtbar, was die eingetragene Geometrie
# bringen muss - und nach der Fahrt, ob sie es gebracht hat (dann IST = neuer
# Feld-Log, SOLL = der alte).
#
# B10.96: das Kurvenverhaeltnis ist hier neu definiert, damit es reproduzierbar
# ist: ueber 10-Frame-Fenster (1 s) mit |datt| >= 1 Grad wird SUMME|daz| /
# SUMME|datt| gebildet (wie viel der Lagebewegung kommt in AOG an). Nur LIVE-
# Frames mit v >= 0,5 m/s.
# =============================================================================
. "$PSScriptRoot\HrLog.ps1"

# FALLE (hier teuer gelernt): die Ergebnisvariablen duerfen NICHT wie die Parameter
# heissen. PowerShell vergleicht Namen ohne Ruecksicht auf Gross/Klein, und
# param([string]$Ist) macht die Variable STARK TYPISIERT - ein $ist = <Hashtable>
# wird dann still per .ToString() zu "System.Collections.Hashtable", und die
# Tabelle bleibt leer, ohne dass irgendwo ein Fehler erscheint.
#
# Ausserdem: Read-HrLog liest mit [IO.File]::ReadAllText, das loest relative Pfade
# gegen das .NET-Arbeitsverzeichnis auf - deshalb hier einmal absolut machen.
$IstLog  = $Ist
$SollLog = $Soll
if (-not [IO.Path]::IsPathRooted($IstLog))  { $IstLog  = Join-Path (Get-Location).Path $IstLog }
if (-not [IO.Path]::IsPathRooted($SollLog)) { $SollLog = Join-Path (Get-Location).Path $SollLog }
if (-not (Test-Path -LiteralPath $IstLog))  { throw "IST-Log nicht gefunden:  $IstLog" }
if (-not (Test-Path -LiteralPath $SollLog)) { throw "SOLL-Log nicht gefunden: $SollLog" }

function Zaehl($a) {
    $h = @{}
    foreach ($x in $a) { $k = "$x"; if (-not $h.ContainsKey($k)) { $h[$k] = 0 }; $h[$k]++ }
    return $h
}

function Kurvenverhaeltnis($d) {
    $n = $d.t.Count
    $sAz = 0.0; $sAtt = 0.0
    for ($i = 10; $i -lt $n; $i += 10) {
        if ($d.v_mps[$i] -lt 0.5) { continue }
        if ($d.str.state[$i] -ne 'LIVE') { continue }
        if ([double]::IsNaN($d.att_hdg_deg[$i]) -or [double]::IsNaN($d.att_hdg_deg[$i - 10])) { continue }
        $dAtt = [math]::Abs((Wrap180 ($d.att_hdg_deg[$i] - $d.att_hdg_deg[$i - 10])))
        if ($dAtt -lt 1.0) { continue }
        $sAz += [math]::Abs((Wrap180 ($d.az_out[$i] - $d.az_out[$i - 10])))
        $sAtt += $dAtt
    }
    if ($sAtt -le 0.0) { return [double]::NaN }
    return ($sAz / $sAtt)
}

function Kennzahlen($f) {
    $d = Read-HrLog $f
    $n = $d.t.Count
    # FALLE: [ordered]@{} wird beim Zurueckgeben aus einer Funktion AUFGEZAEHLT
    # (PowerShell unrollt OrderedDictionary) - die Hashtable bleibt ein Objekt.
    $r = @{ Datei = (Split-Path $f -Leaf); Frames = $n }
    $r['veh_type']     = ($d.veh_type | Where-Object { $_ -gt 0 } | Select-Object -First 1)
    if (-not $r['veh_type']) { $r['veh_type'] = 0 }
    $r['rl_clip_%']    = 100.0 * (@($d.rl_clip  | Where-Object { $_ -ge 1 }).Count) / $n
    # Aussagekraeftiger als der Wert ueber ALLE Frames: im Stand sperrt der Limiter
    # zu Recht (der Deckel geht mit der Geschwindigkeit gegen 0), das drueckt den
    # Mittelwert kuenstlich hoch. 11-08: 20,1 % ueber alle, 15,4 % nur fahrend.
    $nMov = 0; $clipMov = 0
    for ($i = 0; $i -lt $n; $i++) { if ($d.v_mps[$i] -ge 0.5) { $nMov++; if ($d.rl_clip[$i] -ge 1) { $clipMov++ } } }
    $r['rl_clip_mov_%'] = if ($nMov -gt 0) { 100.0 * $clipMov / $nMov } else { [double]::NaN }
    $r['fahrend_%']     = if ($n -gt 0) { 100.0 * $nMov / $n } else { [double]::NaN }
    $r['out_lim_%']    = 100.0 * (@($d.out_lim  | Where-Object { $_ -ge 1 }).Count) / $n
    $r['pc_ok_%']      = 100.0 * (@($d.pc_ok    | Where-Object { $_ -ge 1 }).Count) / $n
    $r['pc_dev_p50']   = (Pct $d.pc_dev 0.5)
    $r['baseLen']      = (@($d.str.rej | Where-Object { $_ -eq 'baseLen' }).Count)
    $r['baseLen_%']    = 100.0 * $r['baseLen'] / $n
    $r['baseline_dev'] = (Pct $d.baseline_dev_pct 0.5)
    $r['Kurvenverh']   = (Kurvenverhaeltnis $d)
    $r['art_half_p50'] = (Pct $d.art_half 0.5)
    $r['art_half_p90'] = (Pct (@($d.art_half | ForEach-Object { [math]::Abs($_) })) 0.9)
    $r['v_p50']        = (Pct $d.v_mps 0.5)
    $r['yaw0_%']       = 100.0 * (@($d.yaw_zeroed | Where-Object { $_ -ge 1 }).Count) / $n
    $z = Zaehl $d.str.rej
    $r['rej']          = (($z.Keys | Sort-Object | ForEach-Object { "$_=$($z[$_])" }) -join ' ')
    $z2 = Zaehl $d.str.state
    $r['state']        = (($z2.Keys | Sort-Object | ForEach-Object { "$_=$($z2[$_])" }) -join ' ')
    $z3 = Zaehl $d.att_q
    $r['att_q']        = (($z3.Keys | Sort-Object | ForEach-Object { "$_=$($z3[$_])" }) -join ' ')
    return $r
}

$mIst  = Kennzahlen $IstLog
$mSoll = Kennzahlen $SollLog

'{0,-14} {1,14} {2,14}  {3}' -f 'Kennzahl', 'IST (Feld)', 'SOLL (Sim)', 'Kriterium'

function Zeile($name, $format, $krit, $bewertung) {
    $a = $mIst[$name]; $b = $mSoll[$name]
    '{0,-14} {1,14} {2,14}  {3} {4}' -f $name, ($format -f $a), ($format -f $b), $bewertung, $krit
}

Zeile 'veh_type'     '{0}'    '2'          $(if ($mSoll['veh_type'] -eq 2) { '[x]' } else { '[ ]' })
Zeile 'pc_ok_%'      '{0:N1} %' '>= 20 %'  $(if ($mSoll['pc_ok_%'] -ge 20) { '[x]' } else { '[ ]' })
Zeile 'Kurvenverh'   '{0:N2}'  '> 0,80'    $(if ($mSoll['Kurvenverh'] -gt 0.8) { '[x]' } else { '[ ]' })
Zeile 'rl_clip_%'    '{0:N1} %' '25...30 %' $(if ($mSoll['rl_clip_%'] -ge 25 -and $mSoll['rl_clip_%'] -le 30) { '[x]' } elseif ($mSoll['rl_clip_%'] -lt 25) { '[x] (darunter = besser)' } else { '[ ]' })
Zeile 'rl_clip_mov_%' '{0:N1} %' '(nur fahrende Frames)' ' '
Zeile 'fahrend_%'    '{0:N0} %' '(v >= 0,5 m/s)' ' '
Zeile 'baseLen_%'    '{0:N1} %' '< 2 %'    $(if ($mSoll['baseLen_%'] -lt 2) { '[x]' } else { '[ ]' })
''
Zeile 'pc_dev_p50'   '{0:N1} Grad' '' ' '
Zeile 'baseline_dev' '{0:N1} %' '' ' '
Zeile 'art_half_p50' '{0:N1} Grad' '(gamma/2 angewandt)' ' '
Zeile 'art_half_p90' '{0:N1} Grad' '' ' '
Zeile 'v_p50'        '{0:N2} m/s' '' ' '
Zeile 'yaw0_%'       '{0:N0} %' '(Modellrate verworfen)' ' '
''
'{0,-14} {1}' -f 'rej (IST)',  $mIst['rej']
'{0,-14} {1}' -f 'rej (SOLL)', $mSoll['rej']
'{0,-14} {1}' -f 'state (IST)', $mIst['state']
'{0,-14} {1}' -f 'state (SOLL)', $mSoll['state']
'{0,-14} {1}' -f 'att_q (SOLL)', $mSoll['att_q']

# ---- Zeitverlauf in Buckets (nur SOLL) -------------------------------------
if ($BucketS -gt 0) {
    $d = Read-HrLog $SollLog
    $n = $d.t.Count
    $step = $BucketS * 10
    ''
    "== Zeitverlauf SOLL, {0}-s-Fenster ==" -f $BucketS
    '   t[s]   v     rl_clip  pc_ok  base  art_half  pc_dev   state (dominant)'
    for ($i = 0; $i -lt $n; $i += $step) {
        $j = [math]::Min($n - 1, $i + $step - 1)
        $m = $j - $i + 1
        $rc = (@($d.rl_clip[$i..$j] | Where-Object { $_ -ge 1 }).Count) * 100.0 / $m
        $po = (@($d.pc_ok[$i..$j] | Where-Object { $_ -ge 1 }).Count) * 100.0 / $m
        $bl = (@($d.str.rej[$i..$j] | Where-Object { $_ -eq 'baseLen' }).Count)
        $ah = (Pct ($d.art_half[$i..$j]) 0.5)
        $pd = (Pct ($d.pc_dev[$i..$j]) 0.5)
        $vv = (Pct ($d.v_mps[$i..$j]) 0.5)
        $zz = Zaehl $d.str.state[$i..$j]
        $dom = ($zz.Keys | Sort-Object { -$zz[$_] } | Select-Object -First 1)
        '  {0,6:N0} {1,5:N2}  {2,6:N0} % {3,5:N0} % {4,4}  {5,6:N1}  {6,6:N1}   {7}' -f ($d.t[$i] / 1000.0), $vv, $rc, $po, $bl, $ah, $pd, $dom
    }
}
