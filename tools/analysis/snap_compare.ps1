# snap_compare.ps1 - vergleicht zwei Sim-Laeufe im Hinblick auf Spruenge/Ausgabe.
# Aufruf: powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\analysis\snap_compare.ps1 vorher.txt nachher.txt
param([string]$Vorher, [string]$Nachher)
Set-Location (Split-Path $PSScriptRoot -Parent) | Out-Null
. (Join-Path $PSScriptRoot 'HrLog.ps1')

function Wrap180s([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }

function Kennzahlen([string]$Pfad) {
    $d = Read-HrLog $Pfad
    $n = $d.t.Count
    $dAz = @(); $dAzRaw = @()
    $snap0 = 0; $snap1 = 0; $snap2 = 0; $klipp = 0
    for ($i = 1; $i -lt $n; $i++) {
        $dt = ($d.t[$i] - $d.t[$i - 1]) / 1000.0
        if ($dt -le 0 -or $dt -gt 0.3) { continue }
        $dAz += (Wrap180s ($d.az_out[$i] - $d.az_out[$i - 1]))
        $v = $d.out_snap[$i]
        if ($v -eq 0) { $snap0++ } elseif ($v -eq 1) { $snap1++ } elseif ($v -eq 2) { $snap2++ }
        if ($d.out_lim[$i] -ge 1) { $klipp++ }
    }
    $betrag = @($dAz | ForEach-Object { [math]::Abs($_) })
    return [pscustomobject]@{
        Datei   = [IO.Path]::GetFileName($Pfad)
        Frames  = $n
        p50     = (Pct $betrag 0.5)
        p99     = (Pct $betrag 0.99)
        Max     = ($betrag | Measure-Object -Maximum).Maximum
        Ueber3  = @($betrag | Where-Object { $_ -gt 3.0 }).Count
        Ueber10 = @($betrag | Where-Object { $_ -gt 10.0 }).Count
        Snap0   = $snap0
        Snap1   = $snap1
        Snap2   = $snap2
        Klipp   = $klipp
    }
}

$a = Kennzahlen $Vorher
$b = Kennzahlen $Nachher
Write-Output ("{0,-34} {1,10} {2,10}" -f 'Groesse', $a.Datei, $b.Datei)
$zeilen = @(
    @('Frames', 'Frames', 'F0'),
    @('|dAz| p50 [Grad]', 'p50', 'F2'),
    @('|dAz| p99 [Grad]', 'p99', 'F2'),
    @('|dAz| max [Grad]', 'Max', 'F2'),
    @('Spruenge > 3 Grad', 'Ueber3', 'F0'),
    @('Spruenge > 10 Grad', 'Ueber10', 'F0'),
    @('snap=0 (halten)', 'Snap0', 'F0'),
    @('snap=1 (durch)', 'Snap1', 'F0'),
    @('snap=2 (frei)', 'Snap2', 'F0'),
    @('Ausgabe geklemmt', 'Klipp', 'F0')
)
foreach ($z in $zeilen) {
    $wertA = $a.($z[1]); $wertB = $b.($z[1])
    Write-Output ("{0,-34} {1,10} {2,10}" -f $z[0], $wertA.ToString($z[2]), $wertB.ToString($z[2]))
}
