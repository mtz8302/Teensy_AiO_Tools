# _a1109_cut.ps1 - 2026-11-09. Ein Log auf N HR-Saetze kuerzen (Replay im 30-s-Fenster).
# Schneidet TEXTUELL am Ende des N-ten '>HR,...<' - das Format bleibt 1:1 erhalten.
param(
    [Parameter(Mandatory = $true)][string]$In,
    [Parameter(Mandatory = $true)][string]$Out,
    [int]$Frames = 3000
)
$t = [IO.File]::ReadAllText($In)
$ms = [regex]::Matches($t, '>HR,')
if ($ms.Count -le $Frames) { [IO.File]::WriteAllText($Out, $t); "unveraendert kopiert: $($ms.Count) Frames"; return }
$pos = $ms[$Frames].Index            # Anfang des (N+1)-ten HR-Satzes
$cut = $t.Substring(0, $pos)
$enc = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($Out, $cut, $enc)
$d = [int](($ms[$Frames - 1].Index) / 1024)
"gekuerzt auf $Frames Frames  ->  $Out  ({0} KB, Quelle {1} KB)" -f [int]($cut.Length / 1024), [int]($t.Length / 1024)
