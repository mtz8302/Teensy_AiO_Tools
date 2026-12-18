# Teilt jeden "used += snprintf(hrBuf...)"-Block an der 15-Argumente-Grenze.
# Schreibt NUR, wenn pro Aufruf die Zahl der %-Platzhalter exakt den Argumenten entspricht.
$p = 'lib\aio_navigation\HeadingBridge.cpp'
$lines = [IO.File]::ReadAllLines($p)
$out = New-Object System.Collections.Generic.List[string]
$report = New-Object System.Collections.Generic.List[string]
$guard = '    if (used <= 0 || used >= (int)sizeof(hrBuf)) return;'

function Split-TopLevel([string]$s) {
    $res = New-Object System.Collections.Generic.List[string]
    $d = 0; $cur = ''
    foreach ($ch in $s.ToCharArray()) {
        if ($ch -eq '(' -or $ch -eq '[') { $d++ }
        if ($ch -eq ')' -or $ch -eq ']') { $d-- }
        if ($ch -eq ',' -and $d -eq 0) { $res.Add($cur.Trim()); $cur = '' } else { $cur += $ch }
    }
    if ($cur.Trim().Length -gt 0) { $res.Add($cur.Trim()) }
    return $res
}

$i = 0; $ok = $true; $nCalls = 0
while ($i -lt $lines.Count) {
    $l = $lines[$i]
    if ($l -notmatch 'used \+= snprintf\(hrBuf \+ used') { $out.Add($l); $i++; continue }
    $hdr = $l
    $fmtLine = $lines[$i + 1]
    $mm = [regex]::Match($fmtLine, '"([^"]*)"')
    if (-not $mm.Success) { $out.Add($l); $i++; continue }
    $fmt = $mm.Groups[1].Value
    $j = $i + 2; $argText = ''
    while ($j -lt $lines.Count) {
        $ln = $lines[$j].TrimEnd()
        if ($ln.EndsWith(');')) { $argText += ' ' + $ln.Substring(0, $ln.Length - 2); break }
        $argText += ' ' + $ln
        $j++
    }
    $toks = Split-TopLevel $argText
    $nSpec = 0; foreach ($ch in $fmt.ToCharArray()) { if ($ch -eq '%') { $nSpec++ } }
    $nCalls++
    if ($nSpec -ne $toks.Count) {
        $ok = $false
        $report.Add("AUFRUF ${nCalls}: PLATZHALTER $nSpec <> ARGUMENTE $($toks.Count) - ABBRUCH")
        $out.Add($l); $i++; continue
    }
    if ($toks.Count -le 15) {   # kleiner Block bleibt ungeteilt
        $out.Add($hdr); $out.Add("                  `"$fmt`",")
        for ($a = 0; $a -lt $toks.Count; $a += 2) {
            $t = $toks[$a]
            if ($a + 1 -lt $toks.Count) { $t += ', ' + $toks[$a + 1] }
            $out.Add('                  ' + $t + $(if ($a + 2 -ge $toks.Count) { ');' } else { ',' }))
        }
        $report.Add("AUFRUF ${nCalls}: $($toks.Count) Argumente - unveraendert")
        $i = $j + 1; continue
    }
    # Plaetze der %-Zeichen, Schnitt am Komma vor dem 16.
    $pos = New-Object System.Collections.Generic.List[int]
    for ($k = 0; $k -lt $fmt.Length; $k++) { if ($fmt[$k] -eq '%') { $pos.Add($k) } }
    $cut = $fmt.LastIndexOf(',', $pos[15])
    $h1 = $fmt.Substring(0, $cut + 1)
    $h2 = $fmt.Substring($cut + 1)
    $t1 = @(); for ($a = 0; $a -lt 15; $a++) { $t1 += $toks[$a] }
    $t2 = @(); for ($a = 15; $a -lt $toks.Count; $a++) { $t2 += $toks[$a] }
    $n1 = 0; foreach ($ch in $h1.ToCharArray()) { if ($ch -eq '%') { $n1++ } }
    $n2 = 0; foreach ($ch in $h2.ToCharArray()) { if ($ch -eq '%') { $n2++ } }
    if ($n1 -ne 15 -or $n2 -ne $t2.Count) {
        $ok = $false
        $report.Add("AUFRUF ${nCalls}: TEILUNG FALSCH ($n1/$n2 gegen 15/$($t2.Count)) - ABBRUCH")
        $out.Add($l); $i++; continue
    }
    foreach ($half in @(@($h1, $t1), @($h2, $t2))) {
        $hf = $half[0]; $ht = $half[1]
        $out.Add($hdr)
        $out.Add("                  `"$hf`",")
        for ($a = 0; $a -lt $ht.Count; $a += 2) {
            $t = $ht[$a]
            if ($a + 1 -lt $ht.Count) { $t += ', ' + $ht[$a + 1] }
            $out.Add('                  ' + $t + $(if ($a + 2 -ge $ht.Count) { ');' } else { ',' }))
        }
        $out.Add($guard)
    }
    $report.Add("AUFRUF ${nCalls}: $($toks.Count) Argumente -> 15 + $($t2.Count) geteilt")
    $i = $j + 1
}
$report | ForEach-Object { $_ }
if ($ok) {
    [IO.File]::WriteAllLines($p, $out)
    "GESCHRIEBEN: $($out.Count) Zeilen (vorher $($lines.Count))"
} else {
    "NICHT GESCHRIEBEN - Pruefung fehlgeschlagen"
}
