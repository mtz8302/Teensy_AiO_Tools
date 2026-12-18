param([string]$Filter = '2026-10-03 16*', [int]$Chunk = 100, [double]$MinV = 0.5)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# CHUNK SCAN: is the body heading (psi) actually the attitude rotated by the mount
# offset, and does it match the direction of travel?
# ---------------------------------------------------------------------------------
#   d1 = wrap(psi - att - 90)   0 = psi is the attitude rotated to the body axis
#                                  (the crosswise mount) -> pass-through is intact
#   d2 = wrap(cog - psi)        0 = the published body heading matches the travel
#   d3 = wrap(cog - att - 90)   0 = the travel matches att+90, i.e. the truth is fine
#                                  and only psi is wrong
# Print one line per chunk so a step in d1 shows WHEN it starts and how big it is.
# =================================================================================
function CircMean($a) {
    if ($a.Count -eq 0) { return [double]::NaN }
    $s = 0.0; $c = 0.0
    foreach ($x in $a) { $r = $x * [math]::PI / 180.0; $s += [math]::Sin($r); $c += [math]::Cos($r) }
    return [math]::Atan2($s, $c) * 180.0 / [math]::PI
}
foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null; try { Write-Host ("[load] {0}" -f $f.Name); $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 100) { continue }
    $n = $d.n
    ''; '================ {0}  ({1} frames, chunk {2})' -f $f.Name, $n, $Chunk
    '    t_s  n  | LIVE att  BRIDGE COAST   rev  |  d1=psi-att-90   d2=cog-psi   d3=cog-att-90'
    for ($s = 0; $s -lt $n; $s += $Chunk) {
        $e = [math]::Min($n - 1, $s + $Chunk - 1)
        $a1 = New-Object System.Collections.Generic.List[double]
        $a2 = New-Object System.Collections.Generic.List[double]
        $a3 = New-Object System.Collections.Generic.List[double]
        $liveAtt = 0; $br = 0; $co = 0; $rev = 0; $cnt = 0
        for ($k = $s; $k -le $e; $k++) {
            if ($d.v_mps[$k] -lt $MinV) { continue }
            $cnt++
            $st = [string]$d.str.state[$k]; $sr = [string]$d.str.src[$k]
            if ($st -eq 'LIVE' -and $sr -eq 'att') { $liveAtt++ }
            if ($st -eq 'BRIDGE') { $br++ }
            if ($st -eq 'COAST') { $co++ }
            if ($d.rev[$k] -ne 0) { $rev++ }
            $a1.Add((Wrap180 ($d.psi_deg[$k] - $d.att_hdg_deg[$k] - 90.0)))
            $a2.Add((Wrap180 ($d.cog_deg[$k] - $d.psi_deg[$k])))
            $a3.Add((Wrap180 ($d.cog_deg[$k] - $d.att_hdg_deg[$k] - 90.0)))
        }
        if ($cnt -lt 10) { continue }
        '{0,7:N0} {1,4} | {2,4:N0} {3,4:N0} {4,5:N0} {5,5:N0} | {6,11:N1} {7,12:N1} {8,13:N1}' -f `
            ($d.t[$s] / 1000.0), $cnt, (100.0 * $liveAtt / $cnt), (100.0 * $br / $cnt), (100.0 * $co / $cnt), `
            (100.0 * $rev / $cnt), (CircMean $a1), (CircMean $a2), (CircMean $a3)
    }
}
