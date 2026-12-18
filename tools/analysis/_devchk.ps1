param([string]$Filter = '')
. "$PSScriptRoot\HrLog.ps1"
$root = Split-Path $PSScriptRoot -Parent | Split-Path -Parent
if ($Filter -eq '') {
    # Default: the NEWEST log in the project root, so after a drive the check is one command.
    $f = @(Get-ChildItem -Path $root -File -Filter '2026-*.txt' | Sort-Object LastWriteTime -Descending)[0]
} else {
    $f = @(Get-ChildItem -Path $root -File -Filter "$Filter.txt" | Sort-Object Name)[0]
}
if ($null -eq $f) { 'no log found'; return }
'log: ' + $f.Name
$d = Read-HrLog $f.FullName
$n = $d.n
'columns matching base|dev|len|hdg|rej:'
for ($i = 0; $i -lt $d.names.Count; $i++) {
    if ($d.names[$i] -match 'base|dev|len|hdg|rej|qf|fix') { '  [{0,3}] {1}' -f $i, $d.names[$i] }
}
''
'   k  baseline_m   dev_pct   implied ref = len/(1+dev/100)'
for ($k = 0; $k -lt 12; $k++) {
    $bm = $d.baseline_m[$k]; $dv = $d.baseline_dev_pct[$k]
    $ref = [double]::NaN
    if ($bm -gt 0.01 -and (1.0 + $dv / 100.0) -ne 0.0) { $ref = $bm / (1.0 + $dv / 100.0) }
    '{0,4} {1,10:N3} {2,9:N2} {3,14:N3}' -f $k, $bm, $dv, $ref
}
''
$refs = @(); $z = 0
for ($k = 0; $k -lt $n; $k++) {
    $bm = $d.baseline_m[$k]; $dv = $d.baseline_dev_pct[$k]
    if ($bm -gt 0.01 -and -not [double]::IsNaN($dv)) {
        if ([math]::Abs($dv) -lt 0.0001) { $z++ } else { $refs += $bm / (1.0 + $dv / 100.0) }
    }
}
'dev_pct == 0 (frame never reached the gate): {0} of {1}' -f $z, $n
'ref samples {0}:  p05 {1:N3}  p50 {2:N3}  p95 {3:N3}' -f $refs.Count, (Pct $refs 0.05), (Pct $refs 0.5), (Pct $refs 0.95)
$absdev = @(); for ($k = 0; $k -lt $n; $k++) { if ($d.baseline_m[$k] -gt 0.01) { $absdev += [math]::Abs($d.baseline_dev_pct[$k]) } }
'|dev_pct| p05 {0:N2} p50 {1:N2} p95 {2:N2}   (>5 %: {3:N1} %)' -f (Pct $absdev 0.05), (Pct $absdev 0.5), (Pct $absdev 0.95), (100.0 * @($absdev | Where-Object { $_ -gt 5.0 }).Count / [math]::Max(1, $absdev.Count))
''
'is the implied ref CONSTANT or does it step? (every 16th frame)'
'    k      t_s    len     dev    ref'
for ($k = 0; $k -lt $n; $k += 16) {
    $bm = $d.baseline_m[$k]; $dv = $d.baseline_dev_pct[$k]
    $ref = [double]::NaN
    if ($bm -gt 0.01) { $ref = $bm / (1.0 + $dv / 100.0) }
    '{0,5} {1,9:N1} {2,7:N3} {3,7:N1} {4,7:N3}' -f $k, ($d.t[$k] / 1000.0), $bm, $dv, $ref
}
''
'ref drift check: p50 of implied ref in 4 quarters'
for ($q = 0; $q -lt 4; $q++) {
    $a = [int]($q * $n / 4); $b = [int](($q + 1) * $n / 4) - 1
    $r = @()
    for ($k = $a; $k -le $b; $k++) { $bm = $d.baseline_m[$k]; if ($bm -gt 0.01) { $r += $bm / (1.0 + $d.baseline_dev_pct[$k] / 100.0) } }
    if ($r.Count -gt 0) { '   Q{0}  frames {1,4}..{2,-4}  ref p50 {3:N3}  p05 {4:N3}  p95 {5:N3}' -f ($q + 1), $a, $b, (Pct $r 0.5), (Pct $r 0.05), (Pct $r 0.95) }
}

