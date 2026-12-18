param([Parameter(Mandatory=$true)][string]$Csv,
      [double]$Wheelbase = 2.14,
      # Body heading = logged azimuth + this value (same convention and value as
      # AgOpenGPS' "dual heading offset"; real value = negative of log field mnt).
      [double]$MountOffsetDeg = -90.0,
      [double]$T = 1.0,
      [double]$MaxStepDeg = 5.0,
      [double]$MinSpeed = 0.5)

$rows = @()
foreach ($l in [System.IO.File]::ReadLines($Csv)) {
    if ($l -like 't,*') { continue }
    $f = $l.Split(',')
    if ($f.Count -lt 17) { continue }
    $rows += [pscustomobject]@{
        t = [int64]$f[0]; dt = [double]$f[1]
        hdg = [double]$f[2] / 100.0; roll = [double]$f[3] / 100.0
        qf = [int]$f[4]; sats = [int]$f[6]; spd = [double]$f[8] / 100.0
        cog = [double]$f[9] / 100.0; steer = [double]$f[10] / 100.0
        dN = [double]$f[12] / 100.0; dE = [double]$f[13] / 100.0
    }
}
$n = $rows.Count
function Wrap([double]$a) { while ($a -gt 180) { $a -= 360 } while ($a -lt -180) { $a += 360 } return $a }
function QfOk([int]$q) { return ($q -ne 0 -and $q -ne 6 -and $q -ne 7) }
function Usable($s) { return ((QfOk $s.qf) -and ($s.hdg -ne 0) -and ($s.sats -gt 0)) }
function Psi($s) { return (Wrap ($s.hdg + $MountOffsetDeg)) }
function Pct($list, [double]$p) { if ($list.Count -eq 0) { return 0.0 }; $s = $list | Sort-Object; return $s[[int][math]::Min($s.Count - 1, [math]::Floor($s.Count * $p))] }

# per-sample step plausibility: an ATTITUDE frame is plausible when the heading
# step and the roll are physically possible
$clean = New-Object 'bool[]' $n
for ($k = 0; $k -lt $n; $k++) { $clean[$k] = (Usable $rows[$k]) }
for ($k = 1; $k -lt $n; $k++) {
    if (-not ($clean[$k] -and $clean[$k - 1])) { continue }
    $dt = $rows[$k].dt / 1000.0
    if ($dt -le 0) { continue }
    if ([math]::Abs((Wrap ($rows[$k].hdg - $rows[$k - 1].hdg))) -gt ($MaxStepDeg * $dt / 0.1)) { $clean[$k] = $false }
    if ([math]::Abs($rows[$k].roll - $rows[$k - 1].roll) -gt 15.0) { $clean[$k] = $false }
}
$nClean = 0; foreach ($c in $clean) { if ($c) { $nClean++ } }
$sp = New-Object System.Collections.Generic.List[double]
foreach ($s in $rows) { $sp.Add($s.spd) | Out-Null }
"FILE $(Split-Path $Csv -Leaf)  n=$n  usable=$((@($rows | Where-Object { Usable $_ })).Count)  after outlier gate=$nClean ($('{0:N2}' -f (100.0 * ($n - $nClean) / $n)) % rejected)"
"speed m/s: p05=$('{0:N2}' -f (Pct $sp 0.05)) p50=$('{0:N2}' -f (Pct $sp 0.5)) p95=$('{0:N2}' -f (Pct $sp 0.95)) max=$('{0:N2}' -f ($sp | Measure-Object -Maximum).Maximum)"

$X = New-Object System.Collections.Generic.List[double]
$Y = New-Object System.Collections.Generic.List[double]
$arcTan = New-Object System.Collections.Generic.List[double]
$arcPsi = New-Object System.Collections.Generic.List[double]
for ($i = 0; $i -lt $n; $i++) {
    if (-not $clean[$i]) { continue }
    if ($rows[$i].spd -lt $MinSpeed) { continue }
    $j = $i
    while ($j -lt $n -and ($rows[$j].t - $rows[$i].t) -lt ($T * 1000)) { $j++ }
    if ($j -ge $n -or -not $clean[$j]) { continue }
    if ([math]::Abs($rows[$j].t - $rows[$i].t - $T * 1000) -gt 200) { continue }
    $ok = $true
    for ($k = $i; $k -le $j; $k++) { if (-not $clean[$k]) { $ok = $false; break } }
    if (-not $ok) { continue }
    $phi = 0.0; $arc = 0.0; $tn = 0.0; $cnt = 0
    for ($k = $i + 1; $k -le $j; $k++) {
        $dt = $rows[$k].dt / 1000.0
        if ($dt -le 0 -or $dt -gt 0.5) { continue }
        $phi += $rows[$k].spd * [math]::Tan($rows[$k].steer * [math]::PI / 180.0) * $dt / $Wheelbase * 180.0 / [math]::PI
        $arc += [math]::Sqrt($rows[$k].dN * $rows[$k].dN + $rows[$k].dE * $rows[$k].dE)
        $tn += [math]::Tan($rows[$k].steer * [math]::PI / 180.0)
        $cnt++
    }
    if ($cnt -eq 0 -or $arc -lt 0.30) { continue }
    $dpsi = Wrap ((Psi $rows[$j]) - (Psi $rows[$i]))
    if ([math]::Abs($dpsi) -lt 1.0) { continue }   # need enough signal
    $X.Add($phi) | Out-Null
    $Y.Add($dpsi) | Out-Null
    $arcTan.Add($arc * ($tn / $cnt) * 180.0 / [math]::PI) | Out-Null
    $arcPsi.Add($dpsi) | Out-Null
}
function Fit($A, $B, [string]$label) {
    $sxx = 0.0; $syy = 0.0; $sxy = 0.0
    for ($k = 0; $k -lt $A.Count; $k++) { $sxx += $A[$k] * $A[$k]; $syy += $B[$k] * $B[$k]; $sxy += $A[$k] * $B[$k] }
    if ($sxx -le 0) { "$label : no data"; return }
    $kOls = $sxy / $sxx
    $tls = ($syy - $sxx + [math]::Sqrt([math]::Pow($syy - $sxx, 2) + 4 * $sxy * $sxy)) / (2 * $sxy)
    $r = $sxy / [math]::Sqrt($sxx * $syy)
    $sse = 0.0
    for ($k = 0; $k -lt $A.Count; $k++) { $sse += [math]::Pow($B[$k] - $kOls * $A[$k], 2) }
    "{0,-34} n={1,-5} corr={2,6:N3} R2={3,6:N3}  OLS k={4,6:N3} (L_eff={5,6:N2} m)  TLS k={6,6:N3} (L_eff={7,6:N2} m)  residRMS={8,6:N2} deg" -f `
        $label, $A.Count, $r, ($r * $r), $kOls, ($Wheelbase / $kOls), $tls, ($Wheelbase / $tls), [math]::Sqrt($sse / [math]::Max(1, $A.Count))
}
"T=$T s  outlier gate=$MaxStepDeg deg/100ms  v>$MinSpeed m/s"
Fit $X $Y "regression  Phi=v*tan(d)/L dt"
Fit $arcTan $arcPsi "regression  arctan via |dp|"
