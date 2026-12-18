param([string]$Filter = '2026-10-04 13-5*', [double]$Off = 88.3, [int]$Show = 0)
. "$PSScriptRoot\HrLog.ps1"
# =================================================================================
# fuse.ps1 - offline replay: does the Step B / Step A change remove the skew?
# ---------------------------------------------------------------------------------
# The HR log carries everything needed to REPLAY the heading filter:
#   yr          the model's yaw rate (deg/s, from the wheel angle)
#   gain/innov  the Kalman correction the filter applied (gain = K1, innov in deg)
#   rl_allowed  the rate bound in deg/s  -> the limiter's dt is what Step B changed
#   sigma_deg   sqrt(p11), the state's 1 sigma  (for the projection's K)
#   proj_ctk / proj_rng / proj_r  the projection's residual, path length and R
#   att_hdg_deg the attitude (body heading = att + Off), travel = the position truth
#
# Four variants are integrated in ONE pass and compared against the logged psi:
#   LOG    the psi the firmware actually had (reference)
#   OLD    the rules before 2026-10-05: allowed step = rl_allowed * 0.01 s (100 Hz tick)
#   NEW    Step B: allowed step = rl_allowed * 0.1 s (the fix rate the measurement lives at)
#   NEW+P  Step A as well: the projection is admitted while the attitude is trusted
#
# Reported: |travel - psi| (the skew AgOpenGPS steers away from) per variant, plus how
# often the limiter had to clip. This is the acceptance PREDICTION for the next field
# log - it cannot replace the drive (gain and covariance evolve, curves are
# approximated), it answers "is the limiter the binding constraint?".
# =================================================================================

foreach ($f in @(Get-ChildItem -File -Filter "$Filter.txt" | Sort-Object Name)) {
    $d = $null
    try { $d = Read-HrLog $f.FullName } catch { continue }
    if ($null -eq $d -or $d.n -lt 200) { continue }
    $n = $d.n

    $psiOld = $d.psi_deg[0]; $psiNew = $d.psi_deg[0]; $psiProj = $d.psi_deg[0]
    $eLog = New-Object System.Collections.Generic.List[double]
    $eOld = New-Object System.Collections.Generic.List[double]
    $eNew = New-Object System.Collections.Generic.List[double]
    $ePrj = New-Object System.Collections.Generic.List[double]
    $cOld = 0; $cNew = 0; $nPrj = 0
    $trace = New-Object System.Collections.Generic.List[string]

    for ($k = 1; $k -lt $n; $k++) {
        $dt = ($d.t_ms[$k] - $d.t_ms[$k - 1]) / 1000.0
        if ($dt -le 0.0 -or $dt -gt 0.3) { $dt = 0.1 }
        $yr = $d.yr[$k]
        $ra = $d.rl_allowed[$k]
        $isAtt = ($d.str.src[$k] -eq 'att') -and ($d.qf[$k] -eq 4)

        # --- OLD: model + attitude, allowed step from the 100 Hz tick -------------
        $psiOld = Wrap360 ($psiOld + $yr * $dt)
        if ($isAtt) {
            $tgt = $d.att_hdg_deg[$k] + $Off
            $st = $d.gain[$k] * (Wrap180 ($tgt - $psiOld))
            $al = $ra * 0.01
            if ([math]::Abs($st) -gt $al) { $st = [math]::Sign($st) * $al; $cOld++ }
            $psiOld = Wrap360 ($psiOld + $st)
        }
        # --- NEW: same, allowed step from the measurement's own interval (0.1 s) --
        $psiNew = Wrap360 ($psiNew + $yr * $dt)
        if ($isAtt) {
            $tgt = $d.att_hdg_deg[$k] + $Off
            $st = $d.gain[$k] * (Wrap180 ($tgt - $psiNew))
            $al = $ra * 0.1
            if ([math]::Abs($st) -gt $al) { $st = [math]::Sign($st) * $al; $cNew++ }
            $psiNew = Wrap360 ($psiNew + $st)
        }
        # --- NEW+P: NEW plus the projection as its own measurement ---------------
        $psiProj = Wrap360 ($psiProj + $yr * $dt)
        if ($isAtt) {
            $tgt = $d.att_hdg_deg[$k] + $Off
            $st = $d.gain[$k] * (Wrap180 ($tgt - $psiProj))
            $al = $ra * 0.1
            if ([math]::Abs($st) -gt $al) { $st = [math]::Sign($st) * $al }
        }

        $sig = $d.sigma_deg[$k]; $pr = $d.proj_r_deg[$k]; $prng = $d.proj_rng_m[$k]
        if ($prng -ge 0.3 -and $pr -gt 0.01 -and $sig -gt 0.01) {
            $pm = $d.psi_deg[$k] - [math]::Atan2($d.proj_ctk_m[$k], $prng) * 57.29577951308232
            $K = ($sig * $sig) / ($sig * $sig + $pr * $pr)
            $st = $K * (Wrap180 ($pm - $psiProj))
            if ([math]::Abs($st) -gt 15.0) { $st = 0.0 }        # rough innovation gate
            $al = $ra * 0.1
            if ([math]::Abs($st) -gt $al) { $st = [math]::Sign($st) * $al }
            $psiProj = Wrap360 ($psiProj + $st); $nPrj++
        }

        $eLog.Add([math]::Abs((Wrap180 ($d.travel[$k] - $d.psi_deg[$k]))))
        $eOld.Add([math]::Abs((Wrap180 ($d.travel[$k] - $psiOld))))
        $eNew.Add([math]::Abs((Wrap180 ($d.travel[$k] - $psiNew))))
        $ePrj.Add([math]::Abs((Wrap180 ($d.travel[$k] - $psiProj))))
        if ($k -ge ($n - 12) -or ($Show -gt 0 -and $k % $Show -eq 0)) {
            $trace.Add(('   {0,7:N1} {1,7:N1} {2,7:N1} {3,7:N1} {4,7:N1} {5,7:N1} {6,7:N1}' -f `
                ($d.t_ms[$k] / 1000.0), $d.travel[$k], $d.psi_deg[$k], $psiOld, $psiNew, $psiProj, ($d.att_hdg_deg[$k] + $Off)))
        }
    }

    ''
    '================ ' + $f.Name + '   (n ' + $n + ')'
    '   |travel - psi|      p50      p90     mean     clipping'
    '   LOG (firmware)  {0,8:N2} {1,8:N2} {2,8:N2}' -f (Pct $eLog 0.5), (Pct $eLog 0.9), (($eLog | Measure-Object -Average).Average)
    '   OLD (tick dt)   {0,8:N2} {1,8:N2} {2,8:N2}   {3} frames' -f (Pct $eOld 0.5), (Pct $eOld 0.9), (($eOld | Measure-Object -Average).Average), $cOld
    '   NEW (Step B)    {0,8:N2} {1,8:N2} {2,8:N2}   {3} frames' -f (Pct $eNew 0.5), (Pct $eNew 0.9), (($eNew | Measure-Object -Average).Average), $cNew
    '   NEW+P (Step A)  {0,8:N2} {1,8:N2} {2,8:N2}   projection in {3} frames' -f (Pct $ePrj 0.5), (Pct $ePrj 0.9), (($ePrj | Measure-Object -Average).Average), $nPrj
    if ($trace.Count -gt 0) {
        ''
        '   last frames:   t   travel |  psiLOG psiOLD psiNEW psiNEWP      att'
        $trace | ForEach-Object { $_ }
    }
}
