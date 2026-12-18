# _a1109_heading.ps1 - 2026-11-09. Zittert das Heading auch bei SAUBEREM Empfang?
#
# Das ist die Kernfrage zu "die Lenkung war unruhig". Wenn die Heading-Rate nur in Frames mit
# schlechter Lage (att_q = 0, uni_hdgsd gross, qf != 4) hoch ist, ist der EMPFANG die Ursache.
# Ist sie auch bei att_q = 1 hoch, ist die AUSGABE (LIVE-Gate reicht das rohe Azimut durch)
# die Ursache - und dann hilft ein Glaettungsfilter, kein Gate.
#
# Messung je Log, nur Fahreframes (v > 0.3), Raten pro Sekunde:
#   dAz   = |wrap(az_out[k] - az_out[k-1])| / dt
#   dAtt  = dasselbe auf der rohen Karosserierichtung
#   n05   = |az_out - median(5 Frames)|      ("Zittern", ~0,5 s)
#   errT  = |wrap(az_out + 88 - travel)|
#   dTgt  = |aog_tgt_deg[k] - aog_tgt_deg[k-1]| / dt   (AOG-Soll, nur Fendt)
# Spalten (0-basiert, gegen HR_HDR des Logs geprueft): 0 t 3 v 5 att 7 qf 12 wheel
#   47 roll_bridge 48 az_out 49 aog_tgt 62 travel 89 uni_hdgsd 91 att_q 124 veh_type
param([string]$Filter = '2026-11-09*.txt')
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }
function W([double]$a) { $a = $a % 360.0; if ($a -gt 180) { $a -= 360 }; if ($a -lt -180) { $a += 360 }; return $a }
function Pk($l, [double]$p) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -eq 0) { return [double]::NaN }; [Array]::Sort($a); return $a[[int][math]::Floor($p * ($a.Count - 1))] }
function Mx($l) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -eq 0) { return [double]::NaN }; return ($a | Measure-Object -Maximum).Maximum }
function Mw($l) { $a = @($l | Where-Object { $_ -eq $_ }); if ($a.Count -eq 0) { return [double]::NaN }; return ($a | Measure-Object -Average).Average }
function Med5($arr, $k) {
    $s = New-Object System.Collections.Generic.List[double]
    for ($q = $k - 2; $q -le $k + 2; $q++) { if ($q -ge 0 -and $q -lt $arr.Count) { $x = $arr[$q]; if ($x -eq $x) { $s.Add($x) } } }
    if ($s.Count -eq 0) { return [double]::NaN }
    $s.Sort(); return $s[[int][math]::Floor($s.Count / 2)]
}

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$logs = @(Get-ChildItem -Path $root -File -Filter $Filter | Sort-Object Name)

foreach ($f in $logs) {
    $rows = [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')
    $t = New-Object System.Collections.Generic.List[double]
    $v = New-Object System.Collections.Generic.List[double]
    $az = New-Object System.Collections.Generic.List[double]
    $at = New-Object System.Collections.Generic.List[double]
    $tr = New-Object System.Collections.Generic.List[double]
    $tg = New-Object System.Collections.Generic.List[double]
    $aq = New-Object System.Collections.Generic.List[int]
    $qf = New-Object System.Collections.Generic.List[int]
    $sd = New-Object System.Collections.Generic.List[double]
    foreach ($m in $rows) {
        $p = $m.Groups['r'].Value.Split(',')
        if ($p.Count -lt 120) { continue }
        $t.Add((N $p[0])); $v.Add((N $p[3])); $az.Add((N $p[48])); $at.Add((N $p[5]))
        $tr.Add((N $p[62])); $tg.Add((N $p[49])); $aq.Add([int](N $p[91])); $qf.Add([int](N $p[7])); $sd.Add((N $p[89]))
    }

    # Raten und Rauschen sammeln, nach Empfangsqualitaet getrennt
    $cls = @{}
    foreach ($k in @('alle', 'att_q=1 sauber', 'att_q=0 gedrosselt', 'att_q=-1 kein Urteil', 'qf=4', 'qf=5', 'qf=0', 'sd<=1', 'sd>1')) {
        $cls[$k] = [pscustomobject]@{ dAz = (New-Object System.Collections.Generic.List[double]); n05 = (New-Object System.Collections.Generic.List[double]); dTgt = (New-Object System.Collections.Generic.List[double]); err = (New-Object System.Collections.Generic.List[double]); n = 0 }
    }
    $n = $t.Count
    for ($k = 1; $k -lt $n; $k++) {
        if (-not ($v[$k] -gt 0.3) -or -not ($v[$k - 1] -gt 0.3)) { continue }
        $dt = ($t[$k] - $t[$k - 1]) / 1000.0
        if ($dt -lt 0.02 -or $dt -gt 0.5) { continue }
        $daz = [math]::Abs((W ($az[$k] - $az[$k - 1]))) / $dt
        $n05 = [math]::Abs($az[$k] - (Med5 $az $k))
        $dtg = if (($tg[$k] -eq $tg[$k]) -and ($tg[$k - 1] -eq $tg[$k - 1]) -and [math]::Abs($tg[$k]) -lt 900) { [math]::Abs($tg[$k] - $tg[$k - 1]) / $dt } else { [double]::NaN }
        $e = [math]::Abs((W ($az[$k] + 88 - $tr[$k]))); if ($e -gt 90) { $e = [double]::NaN }

        $keys = @('alle')
        switch ($aq[$k]) { 1 { $keys += 'att_q=1 sauber' } 0 { $keys += 'att_q=0 gedrosselt' } -1 { $keys += 'att_q=-1 kein Urteil' } }
        $keys += ('qf=' + $qf[$k])
        if ($sd[$k] -gt 0 -and $sd[$k] -le 1) { $keys += 'sd<=1' } elseif ($sd[$k] -gt 1 -and $sd[$k] -lt 900) { $keys += 'sd>1' }
        foreach ($key in $keys) {
            $c = $cls[$key]; if ($null -eq $c) { continue }
            $c.n++; $c.dAz.Add($daz); if ($n05 -eq $n05) { $c.n05.Add($n05) }
            if ($dtg -eq $dtg) { $c.dTgt.Add($dtg) }
            if ($e -eq $e) { $c.err.Add($e) }
        }
    }
    # ---------- Ausgabe
    $order = @('alle', 'att_q=1 sauber', 'att_q=0 gedrosselt', 'att_q=-1 kein Urteil', 'qf=4', 'qf=5', 'qf=0', 'sd<=1', 'sd>1')
    ''
    '=== {0}   Frames {1}' -f $f.Name, $n
    '   {0,-19} {1,5} {2,7} {3,7} {4,7} {5,7} {6,7} {7,7} {8,8}' -f 'Klasse', 'n', 'dAz p50', 'p90', 'p99', '>1/s %', 'n05 p90', 'err p90', 'dTgt p90'
    foreach ($key in $order) {
        $c = $cls[$key]
        if ($null -eq $c -or $c.n -lt 20) { continue }
        $gt1 = 100.0 * (@($c.dAz | Where-Object { $_ -gt 1.0 }).Count) / [Math]::Max(1, $c.n)
        '   {0,-19} {1,5} {2,7:N2} {3,7:N2} {4,7:N1} {5,7:N1} {6,7:N2} {7,7:N1} {8,8:N1}' -f `
            $key, $c.n, (Pk $c.dAz 0.5), (Pk $c.dAz 0.9), (Pk $c.dAz 0.99), $gt1, (Pk $c.n05 0.9), (Pk $c.err 0.9), (Pk $c.dTgt 0.9)
    }
    # Reagiert AOGs Soll auf das Zittern? Zwei Gruppen nach Zittern n05.
    $ruhig = @($cls['alle'].dTgt | Select-Object -First 0)
    $g1 = New-Object System.Collections.Generic.List[double]
    $g2 = New-Object System.Collections.Generic.List[double]
    for ($k = 1; $k -lt $n; $k++) {
        if (-not ($v[$k] -gt 0.3) -or -not ($v[$k - 1] -gt 0.3)) { continue }
        $dt = ($t[$k] - $t[$k - 1]) / 1000.0; if ($dt -lt 0.02 -or $dt -gt 0.5) { continue }
        if (-not (($tg[$k] -eq $tg[$k]) -and ($tg[$k - 1] -eq $tg[$k - 1])) -or [math]::Abs($tg[$k]) -ge 900) { continue }
        $n05 = [math]::Abs($az[$k] - (Med5 $az $k)); if ($n05 -ne $n05) { continue }
        $d = [math]::Abs($tg[$k] - $tg[$k - 1]) / $dt
        if ($n05 -le 0.25) { $g1.Add($d) } elseif ($n05 -gt 1.0) { $g2.Add($d) }
    }
    if ($g1.Count + $g2.Count -gt 40) {
        '   AOG-Soll |dTgt|/dt: bei ruhigem Heading (n05 <= 0,25 Grad) p50 {0,6:N1} p90 {1,6:N1} (n {2})' -f (Pk $g1 0.5), (Pk $g1 0.9), $g1.Count
        '                        bei zittrigem Heading (n05 > 1,0 Grad)   p50 {0,6:N1} p90 {1,6:N1} (n {2})' -f (Pk $g2 0.5), (Pk $g2 0.9), $g2.Count
    }
}
