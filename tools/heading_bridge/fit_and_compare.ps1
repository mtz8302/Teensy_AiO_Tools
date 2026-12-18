param([Parameter(Mandatory=$true)][string]$Csv,
      # Body heading = logged azimuth + this value (same convention and value as
      # AgOpenGPS' "dual heading offset"; real value = negative of log field mnt).
      [double]$MountOffsetDeg = -90.0,
      [double]$Lnom = 2.14,
      [double]$Leff = 2.95,
      [double]$Qpsi = 4.0,
      [double]$Qb = 0.002,
      [double]$Rcog = 9.0,
      [double]$Reff = 25.0,
      [double]$MinSpeed = 0.5)

$rows = @()
foreach ($l in [System.IO.File]::ReadLines($Csv)) {
    if ($l -like 't,*') { continue }
    $f = $l.Split(',')
    if ($f.Count -lt 17) { continue }
    $rows += [pscustomobject]@{
        t = [int64]$f[0]; dt = [double]$f[1]; hdg = [double]$f[2] / 100.0
        roll = [double]$f[3] / 100.0; qf = [int]$f[4]; sats = [int]$f[6]
        spd = [double]$f[8] / 100.0; cog = [double]$f[9] / 100.0
        steer = [double]$f[10] / 100.0
    }
}
$n = $rows.Count
$halfPi = [math]::PI / 2.0

function Wrap([double]$a) { while ($a -gt 180) { $a -= 360 } while ($a -lt -180) { $a += 360 } return $a }
function QfOk([int]$q) { return ($q -ne 0 -and $q -ne 6 -and $q -ne 7) }
function Pct($list, [double]$p) { if ($list.Count -eq 0) { return 0.0 }; $s = $list | Sort-Object; return $s[[int][math]::Min($s.Count - 1, [math]::Floor($s.Count * $p))] }

$truth = New-Object 'double[]' $n
$good = New-Object 'bool[]' $n
for ($k = 0; $k -lt $n; $k++) {
    $ok = ((QfOk $rows[$k].qf) -and ($rows[$k].hdg -ne 0.0) -and ($rows[$k].sats -gt 0))
    if ($ok) {
        $truth[$k] = Wrap ($rows[$k].hdg + $MountOffsetDeg)
        if ($k -gt 0 -and $good[$k - 1] -and ([math]::Abs((Wrap ($truth[$k] - $truth[$k - 1]))) -gt 5.0)) { $ok = $false }
    }
    $good[$k] = $ok
}

$kinA = New-Object 'double[]' $n
$cogA = New-Object 'double[]' $n
$fusA = New-Object 'double[]' $n

$i0 = -1
for ($k = 0; $k -lt $n; $k++) { if ($good[$k]) { $i0 = $k; break } }
if ($i0 -lt 0) { "no truth in this data set"; return }

$kin = $truth[$i0]
$psi = $truth[$i0]
$bias = 0.0
$p11 = 25.0; $p12 = 0.0; $p22 = 1.0

for ($k = $i0; $k -lt $n; $k++) {
    $dt = $rows[$k].dt / 1000.0
    if ($dt -le 0.0) { $dt = 0.1 }
    if ($k -gt $i0) {
        $th = ($rows[$k].steer + $bias) * [math]::PI / 180.0
        $psi = Wrap ($psi + (180.0 / [math]::PI) * $rows[$k].spd * [math]::Tan($th) / $Leff * $dt)
        $kin = Wrap ($kin + (180.0 / [math]::PI) * $rows[$k].spd * [math]::Tan($rows[$k].steer * [math]::PI / 180.0) / $Lnom * $dt)
        $dfb = $dt * [math]::PI / 180.0 * $rows[$k].spd / ($Leff * [math]::Pow([math]::Cos($th), 2))
        $n11 = $p11 + 2.0 * $dfb * $p12 + $dfb * $dfb * $p22 + $Qpsi * $dt
        $n12 = $p12 + $dfb * $p22
        $p22 = $p22 + $Qb * $dt
        $p11 = $n11; $p12 = $n12
    }
    # measurement A: COG, alive while the position fix lives
    if ($rows[$k].spd -gt $MinSpeed) {
        $innov = Wrap ($rows[$k].cog - $psi)
        if ([math]::Abs($innov) -lt 40.0) {
            $S = $p11 + $Rcog
            $K1 = $p11 / $S; $K2 = $p12 / $S
            $psi = Wrap ($psi + $K1 * $innov)
            $bias = $bias + $K2 * $innov
            $p11 = (1.0 - $K1) * $p11
            $p12 = (1.0 - $K1) * $p12
            $p22 = $p22 - $K2 * $p12
        }
    }
    # measurement B: a plausible HPR attitude frame
    if ($good[$k]) {
        $innov = Wrap ($truth[$k] - $psi)
        if ([math]::Abs($innov) -lt 45.0) {
            $S = $p11 + $Reff
            $K1 = $p11 / $S; $K2 = $p12 / $S
            $psi = Wrap ($psi + $K1 * $innov)
            $bias = $bias + $K2 * $innov
            $p11 = (1.0 - $K1) * $p11
            $p12 = (1.0 - $K1) * $p12
            $p22 = $p22 - $K2 * $p12
        }
    }
    $kinA[$k] = $kin; $cogA[$k] = $rows[$k].cog; $fusA[$k] = $psi
}

$eKin = New-Object System.Collections.Generic.List[double]
$eCog = New-Object System.Collections.Generic.List[double]
$eFus = New-Object System.Collections.Generic.List[double]
for ($k = $i0; $k -lt $n; $k++) {
    if (-not $good[$k]) { continue }
    if ($rows[$k].spd -lt $MinSpeed) { continue }
    $eKin.Add([math]::Abs((Wrap ($kinA[$k] - $truth[$k])))) | Out-Null
    $eCog.Add([math]::Abs((Wrap ($cogA[$k] - $truth[$k])))) | Out-Null
    $eFus.Add([math]::Abs((Wrap ($fusA[$k] - $truth[$k])))) | Out-Null
}
function Report($list, [string]$name) {
    if ($list.Count -eq 0) { "$name : n=0"; return }
    $sq = 0.0
    foreach ($v in $list) { $sq += $v * $v }
    "{0,-40} n={1,-5} RMS={2,7:N2}  p50={3,7:N2}  p90={4,7:N2}  max={5,7:N2}" -f `
        $name, $list.Count, [math]::Sqrt($sq / $list.Count), (Pct $list 0.5), (Pct $list 0.9), ($list | Measure-Object -Maximum).Maximum
}
"FILE $(Split-Path $Csv -Leaf)  Lnom=$Lnom Leff=$Leff Qpsi=$Qpsi Qb=$Qb Rcog=$Rcog  v>$MinSpeed"
"open-loop from the first truth sample; final wheel-angle bias estimate b=$('{0:N2}' -f $bias) deg"
Report $eKin "kinematic only, no correction"
Report $eCog "COG only (raw VTG)"
Report $eFus "FUSED kinematic+COG+bias"
$late = New-Object System.Collections.Generic.List[double]
for ($k = [int]($n * 0.7); $k -lt $n; $k++) { if ($good[$k]) { $late.Add([math]::Abs((Wrap ($fusA[$k] - $truth[$k])))) | Out-Null } }
Report $late "FUSED, last 30 % of the run"
