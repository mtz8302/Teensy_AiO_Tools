param(
    [string]$Alt1 = 'sim_soll_log1.txt',
    [string]$Neu1 = 'sim_b97_log1.txt',
    [string]$Alt2 = 'sim_soll_log2.txt',
    [string]$Neu2 = 'sim_b97_log2.txt'
)
# =============================================================================
# B10.97-Gegenprobe: gleitender Mittelwert + Richtungs-Reseed-Schutz
#
#   Rauschen  = |art_half(k) - art_half(k-1)| pro 100-ms-Frame (10-Hz-Log).
#               Die Standardabweichung der 1. Differenz ist ein direktes Mass fuer
#               das Zappeln, das der Betreiber in AOG gesehen hat.
#   Rueckwaerts = Anzahl Frames mit rev = 1 (Log 2: Stillstand mit Positionsrauschen).
# =============================================================================
. "$PSScriptRoot\HrLog.ps1"

$here = (Get-Location).Path
function Abs2($p) { if ([IO.Path]::IsPathRooted($p)) { $p } else { Join-Path $here $p } }
$Alt1 = Abs2 $Alt1; $Neu1 = Abs2 $Neu1; $Alt2 = Abs2 $Alt2; $Neu2 = Abs2 $Neu2

function Rausch($f) {
    $d = Read-HrLog $f
    $n = $d.t.Count
    $sp = New-Object System.Collections.Generic.List[double]
    for ($i = 1; $i -lt $n; $i++) {
        $a = $d.art_half[$i]; $b = $d.art_half[$i - 1]
        if ([double]::IsNaN($a) -or [double]::IsNaN($b)) { continue }
        $sp.Add([math]::Abs($a - $b))
    }
    $m = 0.0
    foreach ($x in $sp) { $m += $x }
    if ($sp.Count -gt 0) { $m /= $sp.Count }
    $v = 0.0
    foreach ($x in $sp) { $v += ($x - $m) * ($x - $m) }
    $sd = if ($sp.Count -gt 1) { [math]::Sqrt($v / ($sp.Count - 1)) } else { 0 }
    [pscustomobject]@{
        Frames   = $n
        p50      = (Pct $sp 0.5)
        p90      = (Pct $sp 0.9)
        p99      = (Pct $sp 0.99)
        max      = ($sp | Measure-Object -Maximum).Maximum
        sd       = $sd
        artP50   = (Pct $d.art_half 0.5)
        artP90   = (Pct (@($d.art_half | ForEach-Object { [math]::Abs($_) })) 0.9)
        rev1     = (@($d.rev | Where-Object { $_ -eq 1 }).Count)
        dirchg   = (@($d.dirchg | Where-Object { $_ -eq 1 }).Count)
        srcAtt   = (@($d.str.src | Where-Object { $_ -eq 'att' }).Count)
        srcCog   = (@($d.str.src | Where-Object { $_ -eq 'cog' }).Count)
    }
}

'== Log 1 (Fahrfahrt): Rauschen des angewandten Knickwinkels =='
'  Sprung pro 100 ms (Grad) -- p50 / p90 / p99 / max / sd, dann art_half p50/p90'
$rA1 = Rausch $Alt1; $rN1 = Rausch $Neu1
'{0,-22} {1,7} {2,8:N3} {3,8:N3} {4,8:N3} {5,7:N2} {6,7:N2} {7,8:N2} {8,8:N2}' -f 'vorher  (alt)', $rA1.Frames, $rA1.p50, $rA1.p90, $rA1.p99, $rA1.max, $rA1.sd, $rA1.artP50, $rA1.artP90
'{0,-22} {1,7} {2,8:N3} {3,8:N3} {4,8:N3} {5,7:N2} {6,7:N2} {7,8:N2} {8,8:N2}' -f 'nachher (neu)', $rN1.Frames, $rN1.p50, $rN1.p90, $rN1.p99, $rN1.max, $rN1.sd, $rN1.artP50, $rN1.artP90
''
'== Log 2 (Stillstand): Rueckwaertsfahne =='
$rA2 = Rausch $Alt2; $rN2 = Rausch $Neu2
'{0,-22} {1,7} {2,8} {3,8} {4,8} {5,8} {6,8}'
'{0,-22} {1,7} {2,8} {3,8} {4,8} {5,8} {6,8}' -f 'Log', 'Frames', 'rev=1', 'dirchg=1', 'artP90', 'src=att', 'src=cog'
'{0,-22} {1,7} {2,8} {3,8} {4,8:N2} {5,8} {6,8}' -f 'vorher  (alt)', $rA2.Frames, $rA2.rev1, $rA2.dirchg, $rA2.artP90, $rA2.srcAtt, $rA2.srcCog
'{0,-22} {1,7} {2,8} {3,8} {4,8:N2} {5,8} {6,8}' -f 'nachher (neu)', $rN2.Frames, $rN2.rev1, $rN2.dirchg, $rN2.artP90, $rN2.srcAtt, $rN2.srcCog
