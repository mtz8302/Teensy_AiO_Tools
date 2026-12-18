param([string]$Match = '2026-10-05', [double]$H1 = 1.0, [double]$H2 = 2.5, [double]$H3 = 5.0)
# =================================================================================
# _rollstep.ps1 (2026-10-05) - Roll-Sprung -> AOG-Positionssprung.
# AOG korrigiert die Position mit Roll (Querversatz = Antennenhoehe * sin(roll)).
# Wir senden roll_bridge_deg (Spalte 48) - DER Wert, den AOG benutzt. Ein Roll-Sprung
# dRoll verschiebt die AOG-Position also um  H * (sin(r+dRoll) - sin(r)).
# Diese Verschiebung steht NICHT in unserem Log (pub_lat/pub_lon ist die Firmware-
# Position VOR der AOG-Rollkorrektur) - deshalb hier explizit gerechnet, fuer drei
# plausible Antennenhoehen H (AOG-Einstellung!).
# =================================================================================
$R2D = 180.0 / [math]::PI
$inv = [Globalization.CultureInfo]::InvariantCulture; $fl = [Globalization.NumberStyles]::Float
function Num($s) { if ($null -eq $s -or $s -isnot [string]) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse($s, $fl, $inv, [ref]$v)) { if ([double]::IsNaN($v) -or [double]::IsInfinity($v)) { return [double]::NaN }; return $v }; return [double]::NaN }
function P($l, [double]$p) { if ($l.Count -eq 0) { return [double]::NaN }; $a = [double[]]$l.ToArray(); [Array]::Sort($a); return $a[[int][math]::Floor($p * ($a.Count - 1))] }
foreach ($f in @(Get-ChildItem -File -Filter '2026-10-05*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName); $hdr = $null
    $rows = New-Object System.Collections.Generic.List[string[]]
    foreach ($l in ($txt -split '<\\r><\\n>')) {
        if ($l.StartsWith('HR_HDR,')) { $hdr = $l.Split(','); continue }
        if ($l.StartsWith('HR,')) { $rows.Add($l.Split(',')) }
    }
    if ($null -eq $hdr) { "$($f.Name): no HR_HDR"; continue }
    $ix = @{}; for ($c = 1; $c -lt $hdr.Count; $c++) { $ix[$hdr[$c].Trim()] = $c }
    $iT = $ix['t_ms']; $iRb = $ix['roll_bridge_deg']; $iR = $ix['roll_deg']; $iSrc = $ix['src']
    if ($null -eq $iRb) { $iRb = $iR }
    $lD = New-Object System.Collections.Generic.List[double]
    $lS1 = New-Object System.Collections.Generic.List[double]
    $lS2 = New-Object System.Collections.Generic.List[double]
    $lS3 = New-Object System.Collections.Generic.List[double]
    $lR = New-Object System.Collections.Generic.List[double]
    $n1 = 0; $n2 = 0; $n3 = 0; $p1 = 0.0; $p2 = 0.0; $p3 = 0.0; $r0 = $null; $t0 = $null
    $n = 0
    foreach ($r in $rows) {
        if ($r.Count -ne $hdr.Count) { continue }
        $t = Num $r[$iT]; $rv = Num $r[$iRb]
        $n++
        if ($rv -ne $rv) { continue }
        if ($rv -gt 0.001) { $lR.Add($rv) }
        if ($null -ne $r0 -and $t -eq $t -and $t0 -eq $t0) {
            $dt = $t - $t0; if ([math]::Abs($dt) -gt 5.0) { $dt = $dt / 1000.0 }
            if ($dt -gt 0.001 -and $dt -lt 2.0) {
                $dr = $rv - $r0
                $lD.Add([math]::Abs($dr))
                $s1 = $H1 * [math]::Abs([math]::Sin(($r0 + $dr) / $R2D) - [math]::Sin($r0 / $R2D))
                $s2 = $H2 * [math]::Abs([math]::Sin(($r0 + $dr) / $R2D) - [math]::Sin($r0 / $R2D))
                $s3 = $H3 * [math]::Abs([math]::Sin(($r0 + $dr) / $R2D) - [math]::Sin($r0 / $R2D))
                $lS1.Add($s1); $lS2.Add($s2); $lS3.Add($s3)
                if ($s1 -gt 0.3) { $n1++ }; if ($s1 -gt $p1) { $p1 = $s1 }
                if ($s2 -gt 0.3) { $n2++ }; if ($s2 -gt $p2) { $p2 = $s2 }
                if ($s3 -gt 0.3) { $n3++ }; if ($s3 -gt $p3) { $p3 = $s3 }
            }
        }
        $r0 = $rv; $t0 = $t
    }
    ''; '================ {0}  (n={1}, Roll-Spalte: {2})' -f $f.Name, $n, $hdr[$iRb]
    '   |dRoll| pro Frame:  p50 {0,5:N2}  p90 {1,5:N2}  p99 {2,6:N2}  max {3,6:N2} Grad' -f (P $lD 0.5), (P $lD 0.9), (P $lD 0.99), (P $lD 1.0)
    '   Roll selbst:        p50 {0,5:N2}  p90 {1,5:N2}  max |roll| {2,6:N2} Grad' -f (P $lR 0.5), (P $lR 0.9), ([math]::Max([math]::Abs((P $lR 0.0)), [math]::Abs((P $lR 1.0))))
    '   AOG-Querversatz H*|d sin(roll)| bei H = {0:N1} m:  p50 {1,5:N2}  p90 {2,5:N2}  max {3,6:N3} m   Frames > 0,3 m: {4}' -f $H1, (P $lS1 0.5), (P $lS1 0.9), $p1, $n1
    '   AOG-Querversatz                                    bei H = {0:N1} m:  p50 {1,5:N2}  p90 {2,5:N2}  max {3,6:N3} m   Frames > 0,3 m: {4}' -f $H2, (P $lS2 0.5), (P $lS2 0.9), $p2, $n2
    '   AOG-Querversatz                                    bei H = {0:N1} m:  p50 {1,5:N2}  p90 {2,5:N2}  max {3,6:N3} m   Frames > 0,3 m: {4}' -f $H3, (P $lS3 0.5), (P $lS3 0.9), $p3, $n3
}
