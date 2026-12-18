$srcFile = (Get-ChildItem -File -Filter '2026-09-30 6-36*' | Select-Object -First 1).FullName
$out = Join-Path (Get-Location) 'log 2026-09-30 synthetic P2.txt'
$t = [IO.File]::ReadAllText($srcFile)
$L = $t -split '<\r><\n>', 0, 'SimpleMatch'
$sb = New-Object System.Text.StringBuilder
$k = 0
foreach ($ln in $L) {
    $i = $ln.IndexOf('HR,')
    if ($i -lt 0) { continue }
    $g = $ln.Substring($i).Split(',')
    if ($g.Count -lt 81) { continue }
    $k++
    # plausible P2 values: the bound from v and the wheel, clipped on every 5th frame
    $v = [double]$g[4]; $wh = [math]::Abs([double]$g[11])
    $allowed = 57.29577951308232 * $v * [math]::Tan(($wh + 2.0) * 0.017453292519943295) / 2.14 + 2.0
    $clip = if (($k % 5) -eq 0) { 1 } else { 0 }
    $path = if (($k % 20) -lt 3) { 1.25 * 18.0 + 2.0 } else { 0.0 }
    $r = if (($k % 3) -eq 0) { 3.4 } else { 1.9 }
    $ci = [System.Globalization.CultureInfo]::InvariantCulture
    $f2 = { param($x) ([double]$x).ToString('0.00', $ci) }
    $null = $sb.Append(($g -join ',')).Append(',0,0,').Append((& $f2 $allowed)).Append(',').Append($clip).
        Append(',').Append((& $f2 $path)).Append(',').Append((& $f2 $r)).Append("<\r><\n>")
}
[IO.File]::WriteAllText($out, $sb.ToString())
Write-Host ("synthetic log written: {0} HR lines, {1} bytes" -f $k, (Get-Item $out).Length)