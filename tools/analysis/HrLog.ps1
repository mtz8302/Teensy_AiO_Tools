# HrLog.ps1 - dot-source this file. Analysis helper, does not touch the firmware.
#   . .\tools\analysis\HrLog.ps1
#   $d = Read-HrLog '2026-10-01 20-21 kreise.txt'
#   $d.t, $d.v, $d.att ...  (double[] per column, by the NAME in HR_HDR)
#   $d.str.src / .state / .rej   (string[] columns)
# Columns are mapped by the HR_HDR line of the same log, so 87-column and 92-column logs both work.
# The 87-col header has no uni_* columns (older build); missing names return $null.

$script:StrCols = @('src','state','rej')

function Wrap180([double]$a) { while ($a -gt 180) { $a -= 360 }; while ($a -lt -180) { $a += 360 }; return $a }
function Wrap360([double]$a) { while ($a -ge 360) { $a -= 360 }; while ($a -lt 0) { $a += 360 }; return $a }
function Pct($a, [double]$p) {
    $s = @($a | Where-Object { -not [double]::IsNaN($_) } | Sort-Object)
    if ($s.Count -eq 0) { return [double]::NaN }
    return [double]$s[[int][math]::Floor($p * ($s.Count - 1))]
}
function Stat($a) {
    $s = @($a | Where-Object { -not [double]::IsNaN($_) })
    if ($s.Count -eq 0) { return [pscustomobject]@{n=0;mean=[double]::NaN;sd=[double]::NaN;p50=[double]::NaN;p90=[double]::NaN;p99=[double]::NaN;max=[double]::NaN} }
    $m = ($s | Measure-Object -Average).Average
    $v = 0.0; foreach ($x in $s) { $v += ($x-$m)*($x-$m) }
    $sd = if ($s.Count -gt 1) { [math]::Sqrt($v/($s.Count-1)) } else { 0 }
    [pscustomobject]@{ n=$s.Count; mean=$m; sd=$sd; p50=(Pct $s 0.5); p90=(Pct $s 0.9); p99=(Pct $s 0.99); max=($s | Measure-Object -Maximum).Maximum }
}

function Read-HrLog([string]$Path) {
    $txt = [IO.File]::ReadAllText($Path)
    $L = $txt -split '<\\r><\\n>'
    $hdr = $null
    $rows = New-Object System.Collections.Generic.List[string[]]
    $events = New-Object System.Collections.Generic.List[string]
    foreach ($l in $L) {
        if ($l.StartsWith('HR_HDR,')) { $hdr = $l.Split(','); continue }
        if ($l.StartsWith('HR,')) { $rows.Add($l.Split(',')); continue }
        if ($l.Length -gt 12 -and $l[0] -eq '[') { $events.Add($l) }
    }
    if ($rows.Count -lt 5) {
        # ZEILENLOSER STROM (">HR,...<"): so schreibt der Simulator, und so kommen auch
        # manche Feld-Logs an (README "Fallen": "field logs are line-less >HR,...< streams").
        # Dieselbe Regel wie in den Werkzeugen: am '>'..'<' trennen, dann wie eine HR-Zeile
        # behandeln (erster Token "HR", danach die Werte).
        $rows.Clear()
        foreach ($mm in [regex]::Matches($txt, '(?:^|>)HR,(?<r>[^<]*)')) {
            $rows.Add(('HR,' + $mm.Groups['r'].Value).Split(','))
        }
    }
    if ($null -eq $hdr) {
        # The header is printed once at boot; a log that was cut later has none. Borrow the header of a
        # reference log with the same column count (87 = P2 build, 92 = with UNIHEADINGA).
        # Fragmente (leere Teile zwischen den Trennern, Tokenzahl 1) duerfen die Spaltenzahl
        # NICHT bestimmen: im 18-47-Log (10-14) waren 1156 Ein-Token-Fragmente haeufiger als
        # die 1100 echten HR-Zeilen, und der Leser griff sich "1" -> n=0, stiller Ausfall.
        $cnt = [int]($rows | Where-Object { $_.Count -ge 10 } |
                     Group-Object { $_.Count } | Sort-Object Count -Descending |
                     Select-Object -First 1).Name
        # FAST PATH: if the version-controlled current header has EXACTLY this column count, use it
        # straight away. Otherwise every log of this folder would be read and scanned just to find a
        # borrowed header - tens of MB per call, which made multi-log tools time out. The count is
        # still validated, so a stale header is never silently accepted (the slow search below stays
        # as the fallback for logs of an older column layout).
        $refFile = Join-Path $PSScriptRoot 'HR_HDR.current.txt'
        # Legacy-Layouts: HR_HDR.<Werteanzahl>.txt (z. B. 121 = Stand vor dem Spalten-Audit
        # 10-14). Damit bleiben alte, kopflose Logs lesbar, waehrend current.txt weiterwandert
        # (Betreiber-Regel 10-14: "die Werkzeuge muessen abwaertskompatibel bleiben").
        $legacyFile = Join-Path $PSScriptRoot ('HR_HDR.{0}.txt' -f ($cnt - 1))
        foreach ($cand in @($legacyFile, $refFile)) {
            if ($null -ne $hdr) { break }
            if (-not (Test-Path $cand)) { continue }
            $names = @()
            foreach ($ln in [IO.File]::ReadAllLines($cand)) {
                $t2 = $ln.Trim()
                if ($t2.Length -gt 0) { $names += $t2 }
            }
            if ($names.Count -eq $cnt) { $hdr = $names }
        }
        # Wildcard instead of literal names: non-ASCII characters in a script file are read with the
        # wrong code page by Windows PowerShell 5.1 when the file has no BOM. The reference is picked by
        # COLUMN COUNT, so a log whose header was cut - and any NEW column count - still maps correctly
        # (the HR header gained att_q/out_snap on 2026-10-02, i.e. 87 -> 92 -> 94 columns).
        $dir = Split-Path $Path -Parent
        $prefer = @('2026-10-0*', '2026-09-3*', '2027-09-7*')
        $cand = New-Object System.Collections.Generic.List[string]
        foreach ($p in $prefer) {
            foreach ($c in (Get-ChildItem -Path $dir -File -Filter "$p.txt" -ErrorAction SilentlyContinue)) {
                if ($c.FullName -ne $Path) { $cand.Add($c.FullName) }
            }
        }
        foreach ($c in $cand) {
            if ($null -ne $hdr) { break }
            try { $t2 = [IO.File]::ReadAllText($c) } catch { continue }
            foreach ($l in ($t2 -split '<\\r><\\n>')) {
                if ($l.StartsWith('HR_HDR,')) {
                    $h = $l.Split(',')
                    if ($h.Count -eq $cnt) { $hdr = $h }
                    break
                }
            }
        }
        if ($null -eq $hdr -or $hdr.Count -ne $cnt) {
            # Last resort: the version-controlled copy of the CURRENT header in this folder.
            # Needed for logs whose capture started after boot (no HR_HDR in the file) and
            # whose column count no older log has. One name per line, first line "HR_HDR".
            # MAINTENANCE: when the firmware adds a log column, append the name here in the
            # same order as HR_HDR in HeadingBridge.cpp. A wrong count is reported, never
            # silently accepted.
            $refFile = Join-Path $PSScriptRoot 'HR_HDR.current.txt'
            $legacyFile = Join-Path $PSScriptRoot ('HR_HDR.{0}.txt' -f ($cnt - 1))
            $found = $false
            foreach ($cand in @($legacyFile, $refFile)) {
                if ($found) { break }
                if (-not (Test-Path $cand)) { continue }
                $names = @()
                foreach ($ln in [IO.File]::ReadAllLines($cand)) {
                    $t2 = $ln.Trim()
                    if ($t2.Length -gt 0) { $names += $t2 }
                }
                if ($names.Count -eq $cnt) { $hdr = $names; $found = $true }
            }
            if (-not $found) {
                $names = @()
                foreach ($ln in [IO.File]::ReadAllLines($refFile)) {
                    $t2 = $ln.Trim()
                    if ($t2.Length -gt 0) { $names += $t2 }
                }
                throw "no HR_HDR in $Path, no reference log for $cnt columns, and $($names.Count) names in HR_HDR.current.txt (update it when the log header changes)"
            }
        }
    }
    $ncol = $hdr.Count
    $good = @($rows | Where-Object { $_.Count -eq $ncol })
    $n = $good.Count
    $d = @{ n = $n; names = $hdr; events = $events; str = @{} }
    for ($c = 1; $c -lt $ncol; $c++) {
        $name = $hdr[$c]
        if ($script:StrCols -contains $name) {
            $arr = New-Object string[] $n
            for ($i = 0; $i -lt $n; $i++) { $arr[$i] = $good[$i][$c] }
            $d.str[$name] = $arr
        } else {
            $arr = New-Object double[] $n
            for ($i = 0; $i -lt $n; $i++) {
                $x = 0.0
                if (-not [double]::TryParse($good[$i][$c], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$x)) { $x = [double]::NaN }
                $arr[$i] = $x
            }
            $d[$name] = $arr
        }
    }
    $d.t = $d['t_ms']
    return [pscustomobject]$d
}
