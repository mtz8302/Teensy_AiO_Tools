# _split_knowledge.ps1 - EINMALIGE Migration (2026-10-11): WISSENSSTAND.md nach Themen aufteilen.
#
# Ergebnis (Betreiber-Entscheidung 10-11):
#   00_ueberblick.md       STAND-Block, Architektur-Entscheidungen, Widerlegt, Messbasis, Luecken
#   10_heading.md          Heading/Fusion
#   20_position.md         Position & Kurs
#   30_richtung.md         Vorwaerts/Rueckwaerts/K-Turn
#   40_vwas.md             VWAS & Lenkwinkel (alle B7.x + die VWAS-Regeln)
#   50_roll.md             Roll
#   60_empfaenger_logs.md  Empfaenger, NMEA, Log-Spalten, Werkzeuge
# Regeln: die globalen B-Nummern bleiben UNVERAENDERT (kein Umnummerieren). Zugeordnet wird
# nach dem HAUPTthema der Zeile (Stichwort-Prioritaet in Klass()); Querthemen stehen im Text.
# Die Quelldatei wird danach ein Verweis-Stub (nichts wird geloescht).
$ErrorActionPreference = 'Stop'
$src = 'knowledge\WISSENSSTAND.md'
$L = [IO.File]::ReadAllLines($src)
$enc = New-Object System.Text.UTF8Encoding($false)

# --- Abschnitte einsammeln ---
$sec = [ordered]@{}
$curKey = 'HEAD'
$sec[$curKey] = New-Object System.Collections.Generic.List[string]
foreach ($ln in $L) {
    if ($ln -match '^##\s+(.+)$') {
        $curKey = ($matches[1] -replace '\s+$', '')
        if (-not $sec.Contains($curKey)) { $sec[$curKey] = New-Object System.Collections.Generic.List[string] }
        continue      # Ueberschrift selbst nicht mitschleppen, wird neu gesetzt
    }
    $sec[$curKey].Add($ln)
}

function Klass([string]$row) {
    if ($row -match 'Roll|roll|Sidehill|sin\(roll\)')                                     { return '50_roll' }
    if ($row -match 'Lenkwinkel|VWAS|countsPerDegree|cpd|sc_b|Keya|Encoder')              { return '40_vwas' }
    if ($row -match 'Richtung|rueckw|Rückw|K-Turn|Umkehr|Zeuge|Veto|Re-Seed|Standstill|Vorderachse|VORDERACHSE') { return '30_richtung' }
    if ($row -match 'Projektion|publiziert|publim|pub_lat|Rampe|Fix-Tor|Ring|Kurs|pub_step|lastUpdateTime|W2')    { return '20_position' }
    if ($row -match 'UNIHEADINGA|QF|Empfaenger|Empfänger|NMEA|hdgsd|Baseline|Satellit|HR-Spalte|Log-Spalte|Spalte') { return '60_empfaenger_logs' }
    return '10_heading'
}

$topic = [ordered]@{
    '10_heading'         = New-Object System.Collections.Generic.List[string]
    '20_position'        = New-Object System.Collections.Generic.List[string]
    '30_richtung'        = New-Object System.Collections.Generic.List[string]
    '40_vwas'            = New-Object System.Collections.Generic.List[string]
    '50_roll'            = New-Object System.Collections.Generic.List[string]
    '60_empfaenger_logs' = New-Object System.Collections.Generic.List[string]
}
$counts = @{}
foreach ($k in $topic.Keys) { $counts[$k] = @{} }

# --- Tabellenzeilen verteilen (Abschnitte 1, 2, 2b, 2c, 7, 8, 9) ---
$srcSections = @($sec.Keys | Where-Object { $_ -match '^1\.|^2\.|^2b\.|^2c\.|^7\.|^8\.|^9\.' })
foreach ($sk in $srcSections) {
    $rows = @($sec[$sk] | Where-Object { $_ -match '^\|\s*(B?\d+\.\d+)\s*\|' })
    if ($rows.Count -eq 0) { continue }
    foreach ($r in $rows) {
        if ($r -match '^\|\s*B7\.') { $k = '40_vwas' } else { $k = Klass $r }
        $topic[$k].Add("<!-- aus $sk -->")
        $topic[$k].Add($r)
        if (-not $counts[$k].ContainsKey($sk)) { $counts[$k][$sk] = 0 }
        $counts[$k][$sk]++
    }
}

# --- Themendateien schreiben ---
$titles = [ordered]@{
    '10_heading'         = '10 Heading & Fusion (H)'
    '20_position'        = '20 Position & Kurs (P)'
    '30_richtung'        = '30 Richtung: vorwaerts / rueckwaerts / K-Turn (D)'
    '40_vwas'            = '40 VWAS & Lenkwinkel (V)'
    '50_roll'            = '50 Roll (R)'
    '60_empfaenger_logs' = '60 Empfaenger, NMEA, Log-Spalten & Werkzeuge (E)'
}
foreach ($k in $topic.Keys) {
    $o = New-Object System.Collections.Generic.List[string]
    $o.Add("# $($titles[$k])")
    $o.Add('')
    $o.Add('**Version 1.0.0 · 2026-10-11 · gilt fuer Logs 2026-09-07 bis 2026-10-11**')
    $o.Add('Aufgeteilt aus `WISSENSSTAND.md` (10-11). **Die B-Nummern sind global und unveraendert** -')
    $o.Add('sie bleiben in allen Verweisen, Commits und Code-Kommentaren gueltig. Zugeordnet nach')
    $o.Add('HAUPThema der Zeile (`<!-- aus ... -->` nennt den Ursprungsabschnitt); Querthemen stehen')
    $o.Add('im Text. Einstiege: `00_ueberblick.md` (2 Minuten) und `symptome.md` (je Betreiberbericht).')
    $o.Add('')
    $o.Add('| # | Befund | Beleg / Begruendung |')
    $o.Add('|---|---|---|')
    foreach ($ln in $topic[$k]) { $o.Add($ln) }
    $o.Add('')
    [IO.File]::WriteAllLines("knowledge\$k.md", $o, $enc)
}

# --- Ueberblick schreiben ---
$ov = New-Object System.Collections.Generic.List[string]
$ov.Add('# Ueberblick: was wir wissen (Einstieg)')
$ov.Add('')
$ov.Add('**Version 1.0.0 · 2026-10-11 · gilt fuer Logs 2026-09-07 bis 2026-10-11**')
$ov.Add('**2-Minuten-Einstieg**: Stand, Architektur-Entscheidungen, was WIDERLEGT ist, die Messbasis')
$ov.Add('und die offenen Luecken. Die Befunde selbst liegen in den Themendateien (IDs global).')
foreach ($sk in @($sec.Keys | Where-Object { $_ -match '^0\.|^3\.|^4\.|^5\.|^6\.' })) {
    $ov.Add('')
    $ov.Add("## $sk")
    foreach ($ln in $sec[$sk]) { $ov.Add($ln) }
}
[IO.File]::WriteAllLines('knowledge\00_ueberblick.md', $ov, $enc)

# --- Stub statt der Quelldatei ---
$stub = @(
    '# WISSENSSTAND.md - VERWIESEN (aufgeteilt am 2026-10-11)',
    '',
    'Der Inhalt wurde nach Themen aufgeteilt (Betreiber-Entscheidung 10-11).',
    'Die **B-Nummern sind unveraendert** und gelten weiter.',
    '',
    '| Wohin | Thema |',
    '|---|---|',
    '| `00_ueberblick.md` | Einstieg: STAND, Entscheidungen, Widerlegt, Messbasis, Luecken |',
    '| `10_heading.md` | Heading/Fusion |',
    '| `20_position.md` | Position & Kurs |',
    '| `30_richtung.md` | Vorwaerts/Rueckwaerts/K-Turn |',
    '| `40_vwas.md` | VWAS & Lenkwinkel |',
    '| `50_roll.md` | Roll |',
    '| `60_empfaenger_logs.md` | Empfaenger, NMEA, Log-Spalten, Werkzeuge |',
    '| `symptome.md` | Einstieg per Betreiberbericht + Chronik |',
    '',
    'Diese Datei nach dem ersten fehlerfreien Lauf loeschen.'
)
[IO.File]::WriteAllLines('knowledge\WISSENSSTAND.md', $stub, $enc)

foreach ($k in $topic.Keys) {
    '{0,-22} {1,4} Zeilen   ({2})' -f $k, $topic[$k].Count, (($counts[$k].GetEnumerator() | Sort-Object Name | ForEach-Object { $_.Key + ':' + $_.Value }) -join ' ')
}
'00_ueberblick.md       {0,4} Zeilen' -f $ov.Count
