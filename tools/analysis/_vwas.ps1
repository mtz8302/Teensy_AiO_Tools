param([string]$Match = '2026-10-04 21-0|2026-10-04 20-5|2026-10-04 20-3')
# =================================================================================
# _vwas.ps1 - the wheel angle ZERO story straight out of the event log.
# The VWAS prints two lines ~1/s (WheelAngleFusion.cpp:289/1364):
#   VWAS zero: res=.. gain=.. trim=.. used=.. gr=.. armed=.. st=.. fits=.. win=../.. nacc=.. bst=.. src=.. qf=.. sat=.. rate=.. roll=.. gpsA=.. bA=.. bD=..
#   VWAS diag: type=.. heading=..(COG q=..) roll=.. speed=.. fixQ=.. gpsHist=../../.. dist=..m gpsValid=.. gpsAngle=.. enc=.. off=.. pred=..
# "trim/used" is the zero the model ends up with (angle = (position+wasOffset)/cpd,
# WheelAngleFusion.h:484), "gpsAngle" the angle the GPS geometry demands, "enc" the
# encoder reading. gpsAngle - enc IS the zero error the model carries into
# omega = 57.3*v*tan(delta)/L - i.e. straight into the heading (psi).
# =================================================================================
foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $t = [IO.File]::ReadAllText($f.FullName)
    $L = $t -split '<\\r><\\n>'
    ''; '================ {0}' -f $f.Name
    $z = 0; $dg = 0
    foreach ($l in $L) {
        # FALLE (10-11): in den Event-Logs folgt auf den Trenner <\r><\n> noch ein echtes CRLF.
        # Ohne TrimStart scheitert das StartsWith('[') und es wird nur die ERSTE Zeile gelesen.
        $l = $l.TrimStart([char]13, [char]10, [char]32, [char]9)
        if (-not $l.StartsWith('[')) { continue }
        if ($l -match 'VWAS zero:') {
            $z++
            if ($z % 10 -ne 1) { continue }
            $ts = ($l -split '\]')[0].TrimStart('[')
            $res = [regex]::Match($l, 'res=([-+0-9.]+)').Groups[1].Value
            $gn = [regex]::Match($l, 'gain=([-+0-9.]+)').Groups[1].Value
            $tr = [regex]::Match($l, 'trim=([-+0-9.]+)').Groups[1].Value
            $us = [regex]::Match($l, 'used=([-+0-9.]+)').Groups[1].Value
            $st = [regex]::Match($l, 'st=([-+0-9]+)').Groups[1].Value
            $ft = [regex]::Match($l, 'fits=([-+0-9]+)').Groups[1].Value
            $bs = [regex]::Match($l, 'bst=([A-Za-z]+)').Groups[1].Value
            $ra = [regex]::Match($l, 'rate=([-+0-9.]+)').Groups[1].Value
            $ga = [regex]::Match($l, 'gpsA=([-+0-9.]+)').Groups[1].Value
            $ba = [regex]::Match($l, 'bA=([-+0-9.]+)').Groups[1].Value
            '   {0}  zero res={1,7} trim={2,7} used={3,7} gain={4,5} st={5} fits={6,3} bst={7,-2} rate={8,5} gpsA={9,7} bA={10,7}' -f `
                $ts, $res, $tr, $us, $gn, $st, $ft, $bs, $ra, $ga, $ba
        } elseif ($l -match 'VWAS diag:') {
            $dg++
            if ($dg % 10 -ne 1) { continue }
            $ts = ($l -split '\]')[0].TrimStart('[')
            $hd = [regex]::Match($l, 'heading=([-+0-9.]+)').Groups[1].Value
            $sp = [regex]::Match($l, 'speed=([-+0-9.]+)').Groups[1].Value
            $ga = [regex]::Match($l, 'gpsAngle=([-+0-9.]+)').Groups[1].Value
            $en = [regex]::Match($l, 'enc=([-+0-9.]+)').Groups[1].Value
            $of = [regex]::Match($l, 'off=([-+0-9.]+)').Groups[1].Value
            $pr = [regex]::Match($l, 'pred=([-+0-9.]+)').Groups[1].Value
            $q = [regex]::Match($l, 'fixQ=([-+0-9]+)').Groups[1].Value
            $ro = [regex]::Match($l, 'roll=([-+0-9.]+)').Groups[1].Value
            '   {0}  diag hdg={1,7} speed={2,6} fixQ={3} roll={4,8} gpsAngle={5,7} enc={6,7} off={7,7} pred={8,7}' -f `
                $ts, $hd, $sp, $q, $ro, $ga, $en, $of, $pr
        }
    }
    '   -> {0} VWAS-zero lines, {1} VWAS-diag lines (jeder 10. gedruckt)' -f $z, $dg
}
