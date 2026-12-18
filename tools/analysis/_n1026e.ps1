# _n1026e.ps1 - Vorher/Nachher auf GERADEN (Sitzung 10-26).
# Frage: bringen die Fixes B10.34...B10.58 uns den GRUNDZIELE-Zielen naeher?
# Nur GERADE Frames (|yr| < 1 Grad/s, v > 1 m/s), damit Kurven die Zahlen nicht aufblaehen:
#   RATE   p99 |daz_out|/dt ueber 0,5 s   (Ziel <= 1 Grad/s)
#   BAND   p90 |travel - (az_out+88)|     (Ziel <= 2 Grad auf Geraden)
# Dazu: Anteil att_q=0, Quellenverteilung, cr_resid (wenn vorhanden).
param([string[]]$Filter = @('2026-10-11 6-52*', '2026-10-11 6-57*', '2026-10-11 7-01*',
                            '2026-10-12 12-38*', '2026-10-12 12-30*', '2026-10-26*'))
$Root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $PSScriptRoot 'HrLog.ps1')
function P([double[]]$x, [double]$q) { if ($x.Count -eq 0) { return [double]::NaN }; $s = @($x | Sort-Object); return $s[[int][math]::Floor($q * ($s.Count - 1))] }

$rows = @()
foreach ($pat in $Filter) {
    foreach ($f in Get-ChildItem -Path $Root -File -Filter $pat | Sort-Object Name) {
        $d = Read-HrLog $f.FullName
        if ($d.n -lt 100) { continue }
        $hasYr = $null -ne $d.yr; $hasAtt = $null -ne $d.att_q; $hasSrc = $null -ne $d.az_src
        $rates = @(); $skew = @(); $nStr = 0; $att0 = 0; $srcCnt = @{}
        $rGut = @(); $sGut = @(); $rBad = @(); $sBad = @(); $nGut = 0; $nBad = 0
        $attVsPos = @()
        for ($i = 5; $i -lt $d.n; $i++) {
            if ($d.v_mps[$i] -lt 1.0) { continue }
            if ($hasYr -and [math]::Abs($d.yr[$i]) -ge 1.0) { continue }
            $nStr++
            if ($hasAtt -and $d.att_q[$i] -eq 0) { $att0++ }
            if ($hasSrc) { $k = [int]$d.az_src[$i]; if ($srcCnt.ContainsKey($k)) { $srcCnt[$k]++ } else { $srcCnt[$k] = 1 } }
            $sk = $null
            if ($d.travel[$i] -ne 0) {
                $sk = [math]::Abs((Wrap180 ($d.travel[$i] - ($d.az_out[$i] + 88))))
                $skew += $sk
            }
            # Lage gegen Position: die Gegenprobe, die GRUNDZIELE 1.2 fordert
            if ($d.travel[$i] -ne 0 -and $d.uni_hdg[$i] -ne 0 -and $d.fixQ[$i] -ge 4) {
                $attVsPos += [math]::Abs((Wrap180 ($d.travel[$i] - ($d.uni_hdg[$i] + 88))))
            }
            $rt = $null
            $dd = ($d.t[$i] - $d.t[$i - 5]) / 1000.0
            if ($dd -gt 0.2 -and $dd -lt 2.0) {
                $rt = [math]::Abs((Wrap180 ($d.az_out[$i] - $d.az_out[$i - 5]))) / $dd
                $rates += $rt
            }
            # Empfangslage: gut = RTK-fix UND ruhige Lage
            $gut = ($d.fixQ[$i] -ge 4) -and ($d.uni_hdgsd[$i] -lt 1.0)
            if ($gut) { $nGut++; if ($null -ne $rt) { $rGut += $rt }; if ($null -ne $sk) { $sGut += $sk } }
            else { $nBad++; if ($null -ne $rt) { $rBad += $rt }; if ($null -ne $sk) { $sBad += $sk } }
        }
        if ($nStr -lt 50) { continue }
        $cr = $null
        if ($null -ne $d.cr_resid) { $c = @($d.cr_resid | Where-Object { $_ -gt 0 }); if ($c.Count -gt 20) { $cr = P $c 0.9 } }
        $srcTxt = if ($hasSrc) { (($srcCnt.GetEnumerator() | Sort-Object Name | ForEach-Object { '{0}:{1:N0}' -f $_.Key, (100.0 * $_.Value / $nStr) }) -join ' ') } else { 'n/a' }
        $rows += [pscustomobject]@{
            Log = $f.Name.Substring(0, [Math]::Min(28, $f.Name.Length))
            n = $nStr
            RateGutP99 = if ($rGut.Count -gt 30) { [math]::Round((P $rGut 0.99), 1) } else { -1 }
            SkewGutP90 = if ($sGut.Count -gt 30) { [math]::Round((P $sGut 0.9), 1) } else { -1 }
            nGut = [math]::Round(100.0 * $nGut / $nStr, 0)
            RateSchlP99 = if ($rBad.Count -gt 30) { [math]::Round((P $rBad 0.99), 1) } else { -1 }
            SkewSchlP90 = if ($sBad.Count -gt 30) { [math]::Round((P $sBad 0.9), 1) } else { -1 }
            AttQ0 = if ($hasAtt) { [math]::Round(100.0 * $att0 / $nStr, 0) } else { -1 }
            LageVsPosP90 = [math]::Round((P $attVsPos 0.9), 1)
            CrP90 = if ($null -ne $cr) { [math]::Round($cr, 1) } else { -1 }
        }
    }
}
$rows | Format-Table -AutoSize | Out-String -Width 200
