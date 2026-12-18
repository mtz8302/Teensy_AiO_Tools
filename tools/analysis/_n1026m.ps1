# _n1026m.ps1 - P3' (harte Ausgabe-Notbremse 60 Grad/s) messen: jedes Feldlog durch den
# Sim replayen und die Geraden-Metriken auf dem SIM-Ausgang berechnen (Vergleich = Feld).
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'HrLog.ps1')
function P([double[]]$x, [double]$q) { if ($x.Count -eq 0) { return [double]::NaN }; $s = @($x | Sort-Object); return $s[[int][math]::Floor($q * ($s.Count - 1))] }

$exe = Join-Path $Root '.pio\build\sim\program.exe'
$logs = @(Get-ChildItem -Path $Root -File -Filter '2026-10-26*' | Sort-Object Name)
$logs += @(Get-ChildItem -Path $Root -File -Filter '2026-10-14 18-53*')
$k = 0
foreach ($f in $logs) {
    $k++
    $out = Join-Path $env:TEMP ("_rp{0}.txt" -f $k)
    if (Test-Path $out) { Remove-Item $out -Force }
    $p = Start-Process -FilePath $exe -ArgumentList "`"$($f.FullName)`"", "`"$out`"", '127.0.0.1', 'nofeed' -PassThru -WindowStyle Hidden -RedirectStandardOutput (Join-Path $env:TEMP "_rp$k.log")
    $null = $p.WaitForExit(240000)
    if (-not (Test-Path $out)) { "=== {0}: SIM SCHRIEB NICHTS" -f $f.Name; continue }
    $d = Read-HrLog $out
    $hasYr = $null -ne $d.yr
    $rG = @(); $rB = @(); $sk = @()
    for ($i = 5; $i -lt $d.n; $i++) {
        if ($d.v_mps[$i] -lt 1.0) { continue }
        if ($hasYr -and [math]::Abs($d.yr[$i]) -ge 1.0) { continue }
        $dd = ($d.t[$i] - $d.t[$i - 5]) / 1000.0
        if ($dd -gt 0.2 -and $dd -lt 2.0) {
            $rt = [math]::Abs((Wrap180 ($d.az_out[$i] - $d.az_out[$i - 5]))) / $dd
            if (($d.fixQ[$i] -ge 4) -and ($d.uni_hdgsd[$i] -lt 1.0)) { $rG += $rt } else { $rB += $rt }
        }
        if ($d.travel[$i] -ne 0) { $sk += [math]::Abs((Wrap180 ($d.travel[$i] - ($d.az_out[$i] + 88)))) }
    }
    $all = @($rG + $rB)
    "=== {0,-30} SIM: Rate p99 gut {1,5:N1} schlecht {2,5:N1} | max {3,6:N1} | Band p90 {4,5:N1}" -f `
        $f.Name.Substring(0, [Math]::Min(28, $f.Name.Length)), (P $rG 0.99), (P $rB 0.99), `
        ($all | Measure-Object -Maximum).Maximum, (P $sk 0.9)
}
