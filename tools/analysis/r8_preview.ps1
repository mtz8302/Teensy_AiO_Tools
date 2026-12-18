param([string]$Filter = '2026-10-02 16-*', [double]$MinInnov = 3.0)
. "$PSScriptRoot\HrLog.ps1"
# ---------------------------------------------------------------------------------
# DRY RUN of R8 ("the model must not work against a trusted attitude") on existing logs.
# It counts the frames where the guard WOULD have fired:
#   attitude trusted (qf 4 AND the attitude is the active source) AND
#   |last innovation| >= MinInnov  AND  sign(yr) != sign(innovation)
# A count near 0 on normal driving and high inside a manoeuvre is exactly what we want; a
# high count on straight driving would mean the threshold is too low.
#
#   .\r8_preview.ps1 -Filter '2026-10-02 16-*'
#   .\r8_preview.ps1 -Filter '2026-10-01 20-*'
# ---------------------------------------------------------------------------------
"{0,-50} {1,6} {2,8} {3,8} {4,9} {5,9} {6,9}" -f 'log','fr','trusted','largeInn','R8 would fire','  in turn','  in straight'
$files = Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name
foreach ($f in @($files)) {
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 20) { continue }
    if ($null -eq $d.innov -or $null -eq $d.yr) { "{0,-50}   (no innov/yr columns)" -f $f.Name; continue }
    $n = $d.n; $trusted = 0; $strt = 0; $turn = 0
    $innovStrt = New-Object System.Collections.Generic.List[double]
    $innovTurn = New-Object System.Collections.Generic.List[double]
    $oppStrt = New-Object System.Collections.Generic.List[double]
    $oppTurn = New-Object System.Collections.Generic.List[double]
    for ($k = 0; $k -lt $n; $k++) {
        if (($d.qf[$k] -ne 4) -or ($d.str.src[$k] -ne 'att')) { continue }
        $trusted++
        $innov = $d.innov[$k]; $yr = $d.yr[$k]
        $isTurn = ([math]::Abs($d.wheel_deg[$k]) -gt 5.0)
        if ($isTurn) { $turn++ } else { $strt++ }
        $opposed = (($yr -ne 0) -and ($innov -ne 0) -and (($yr -gt 0) -ne ($innov -gt 0)))
        if ($opposed) { if ($isTurn) { $oppTurn.Add([math]::Abs($innov)) } else { $oppStrt.Add([math]::Abs($innov)) } }
    }
    "{0,-50} {1,6} | trusted {2,6} (straight {3,5} / turn {4,5})" -f $f.Name, $n, $trusted, $strt, $turn
    '     opposed model: straight {0,5} frames, |innov| p50 {1:N1} p90 {2:N1} max {3:N1} deg | turn {4,5} frames, p50 {5:N1} p90 {6:N1} max {7:N1} deg' -f `
        $oppStrt.Count, (Pct $oppStrt 0.5), (Pct $oppStrt 0.9), (($oppStrt | Measure-Object -Maximum).Maximum), `
        $oppTurn.Count, (Pct $oppTurn 0.5), (Pct $oppTurn 0.9), (($oppTurn | Measure-Object -Maximum).Maximum)
    $row = '     fire @ thr  3/6/10/15/20 deg : straight '
    foreach ($t in @(3.0, 6.0, 10.0, 15.0, 20.0)) {
        $row += ('{0}/{1} ' -f @($oppStrt | Where-Object { $_ -ge $t }).Count, @($oppTurn | Where-Object { $_ -ge $t }).Count)
    }
    $row
}
''
'"opposed model" = frames where the kinematic model pointed against a trusted attitude.'
'"fire @ thr" = how many of those would be suppressed per threshold, straight / turn.'
'Choose the threshold so that the STRAIGHT column stays ~0 (no model loss in normal driving)'
'while the TURN column still catches the manoeuvre - the 2026-10-02 16-27 K-turn sits at 17...31 deg.'