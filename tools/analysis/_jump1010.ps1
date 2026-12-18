# _l1009jump.ps1 - Die grossen Schritte in der PUBLIZIERTEN Position auflisten.
# Frage: ist der 30-m-Sprung ein Empfaengerfehler oder unsere Projektions-Umschaltung?
$inv = [Globalization.CultureInfo]::InvariantCulture
$fl = [Globalization.NumberStyles]::Float
function N($s) { if ($null -eq $s) { return [double]::NaN }; $v = 0.0; if ([double]::TryParse(('' + $s).Trim(), $fl, $inv, [ref]$v)) { return $v }; return [double]::NaN }

foreach ($f in @(Get-ChildItem -File -Filter '2026-10-10*.txt' | Sort-Object Name)) {
    '  --- {0}' -f $f.Name
    $prev = $null
    $big = 0
    foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), '(?:^|>)HR,(?<r>[^<]*)')) {
        $p = $m.Groups['r'].Value.Split(','); if ($p.Count -lt 100) { continue }
        $la = N $p[98]; $lo = N $p[99]; $t = N $p[0]; $v = N $p[3]
        if (($la -eq $la) -and ($lo -eq $lo) -and ($la -ne 0)) {
            if ($null -ne $prev) {
                $dt = ($t - $prev.t) / 1000.0
                if (($dt -gt 0.02) -and ($dt -lt 1.0)) {
                    $dy = ($la - $prev.la) * 111320.0
                    $dx = ($lo - $prev.lo) * 111320.0 * [math]::Cos($la * [math]::PI / 180.0)
                    $d = [math]::Sqrt($dx * $dx + $dy * $dy)
                    if ($d -gt 1.0) {
                        $big++
                        '     t={0,7:N0} v={1,4:N2} dt={2,4:N3} Schritt={3,6:N2} m | fixQ={4} qf={5} sats={6} | publim {7}->{8} | pos_sigma {9,5:N2} pos_age {10,4:N0} | az_out {11,6:N1} att {12,6:N1} | roll_src {13}->{14} roll_raw {15,6:N1} | nmea_dif {16,6:N3}' -f `
                            $t, $v, $dt, $d, (N $p[9]), (N $p[7]), (N $p[8]), $prev.pl, (N $p[65]), (N $p[40]), (N $p[32]), (N $p[48]), (N $p[5]), $prev.rs, ('' + $p[75]), (N $p[6]), (N $p[100])
                    }
                }
            }
            $prev = [pscustomobject]@{ la = $la; lo = $lo; t = $t; pl = (N $p[65]); rs = ('' + $p[75]) }
        }
    }
    '     Schritte >1 m: {0}' -f $big
}
