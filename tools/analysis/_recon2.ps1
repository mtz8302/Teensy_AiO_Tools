param([string]$Match = '2026-10-04 20-5|2026-10-04 21-0')
. "$PSScriptRoot\HrLog.ps1"
# roll_src / roll_susp / imu_flags are STRING columns in the HR line. Read-HrLog only knows the
# three it was written for and would return NaN for them, so extend the list BEFORE the first
# call (Read-HrLog reads $script:StrCols at call time; dot-sourcing put it in this scope).
$script:StrCols = @('src', 'state', 'rej', 'roll_src', 'roll_susp', 'imu_flags')
# =================================================================================
# RECON of the two 20-59 / 21-03 logs (operator 2026-10-05: "beide fahren schraeg",
# X axis should be active, settings re-sent from AOG before the second log).
# Question 1: what does the new IMU, line really contain - and does the swap flag it
#             prints (bnoParser->getSwapXY()) agree with what is APPLIED?
#             IMUProcessor applies configManager.getIsUseYAxis(); parsePacket() ALSO
#             swaps when isSwapXY is set. Two independent switches, one log column.
# Question 2: are the parser's pitch/roll plausible at all (standstill, level ground)?
#             Compare against the receiver's own roll, which is an independent sensor.
# =================================================================================
$ESC = [regex]::Escape('<\r><\n>')

function ColStats($name, $arr) {
    $v = @($arr | Where-Object { -not [double]::IsNaN($_) })
    if ($v.Count -eq 0) { '   {0,-22} (keine Werte)' -f $name; return }
    $mi = ($v | Measure-Object -Minimum).Minimum
    $ma = ($v | Measure-Object -Maximum).Maximum
    $sd = 0.0; $m = ($v | Measure-Object -Average).Average
    foreach ($x in $v) { $sd += ($x - $m) * ($x - $m) }
    $sd = [math]::Sqrt($sd / [math]::Max(1, $v.Count - 1))
    '   {0,-22} n {1,4}  p10 {2,8:N2}  p50 {3,8:N2}  p90 {4,8:N2}  min {5,8:N2}  max {6,8:N2}  sd {7,6:N2}' -f `
        $name, $v.Count, (Pct $v 0.1), (Pct $v 0.5), (Pct $v 0.9), $mi, $ma, $sd
}

foreach ($f in @(Get-ChildItem -File -Filter '*.txt' | Where-Object { $_.Name -match $Match } | Sort-Object Name)) {
    $txt = [IO.File]::ReadAllText($f.FullName)
    $L = $txt -split $ESC
    $hdrLine = ($L | Where-Object { $_.StartsWith('HR_HDR,') } | Select-Object -First 1)
    $names = @()
    if ($hdrLine) { $names = $hdrLine.Split(',') }

    # ---------- IMU, line ---------------------------------------------------------
    $imu = @($L | Where-Object { $_.StartsWith('IMU,') })
    $cYaw = @(); $cPit = @(); $cRol = @(); $cARol = @(); $cAPit = @(); $cSw = @(); $cRate = @()
    foreach ($l in $imu) {
        $p = $l.Split(',')
        if ($p.Count -lt 9) { continue }
        $cYaw += [double]$p[2]; $cPit += [double]$p[3]; $cRol += [double]$p[4]
        $cARol += [double]$p[5]; $cAPit += [double]$p[6]; $cSw += [double]$p[7]; $cRate += [double]$p[8]
    }
    $swapApplied = 0; $swapFlag = 0
    foreach ($x in $cSw) { if ($x -ne 0) { $swapFlag++ } }
    for ($i = 0; $i -lt $cARol.Count; $i++) { if ([math]::Abs($cARol[$i] - $cPit[$i]) -lt 0.05) { $swapApplied++ } }

    ''; '================ {0}' -f $f.Name
    '   HR-Spalten: {0}   (Names: {1})' -f $(if ($hdrLine) { ($names.Count - 1) } else { 0 }), `
        (($names | Select-Object -Skip 1 | Where-Object { $_ -match 'roll|pitch|att|imu|hf|mount|slip' }) -join ' ')
    '   IMU,-Zeilen {0}   parsebare {1}' -f $imu.Count, $cARol.Count
    '   PARSER roh (wie im Log):' ; ColStats 'yaw' $cYaw; ColStats 'pitch' $cPit; ColStats 'roll' $cRol; ColStats 'yawRate(angVel/10)' $cRate
    '   ANGEWENDET (currentData):' ; ColStats 'roll  applied' $cARol; ColStats 'pitch applied' $cAPit
    '   SWAP: Spalte swapXY!=0 in {0} von {1} Zeilen;  appliedRoll == parserPitch in {2} von {1}' -f `
        $swapFlag, @($cSw).Count, $swapApplied

    # ---------- HR: src/state mix -------------------------------------------------
    $d = $null; try { $d = Read-HrLog $f.FullName } catch { Write-Host ('   [HR skip] ' + $_.Exception.Message); continue }
    $n = $d.n
    $st = @{}; $sr = @{}
    for ($k = 0; $k -lt $n; $k++) {
        $a = [string]$d.str.state[$k]; $b = [string]$d.str.src[$k]
        if ($st.ContainsKey($a)) { $st[$a]++ } else { $st[$a] = 1 }
        if ($sr.ContainsKey($b)) { $sr[$b]++ } else { $sr[$b] = 1 }
    }
    '   HR-Frames {0}' -f $n
    '   state: ' + (($st.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $n) }) -join '  ')
    '   src  : ' + (($sr.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $n) }) -join '  ')

    # ---------- RVK quality + roll comparison ------------------------------------
    $nFix = 0; $nRtk = 0
    for ($k = 0; $k -lt $n; $k++) { if ($d.fixQ[$k] -ge 4) { $nFix++ }; if ($d.qf[$k] -eq 4) { $nRtk++ } }
    '   fixQ>=4: {0:N0}%   qf==4: {1:N0}%' -f (100.0 * $nFix / $n), (100.0 * $nRtk / $n)

    $stand = @(); $standRol = @(); $standRolB = @(); $standImuRol = @(); $standSrc = @{}
    for ($k = 0; $k -lt $n; $k++) {
        if ($d.v_mps[$k] -lt 0.25) {
            $stand += $k
            if (-not [double]::IsNaN($d.roll_deg[$k])) { $standRol += $d.roll_deg[$k] }
            if ($names -contains 'roll_bridge_deg' -and -not [double]::IsNaN($d.roll_bridge_deg[$k])) { $standRolB += $d.roll_bridge_deg[$k] }
            if ($names -contains 'imu_roll' -and -not [double]::IsNaN($d.imu_roll[$k])) { $standImuRol += $d.imu_roll[$k] }
            if ($names -contains 'roll_src') { $x = [string]$d.str.roll_src[$k]; if ($standSrc.ContainsKey($x)) { $standSrc[$x]++ } else { $standSrc[$x] = 1 } }
        }
    }
    '   Standstill-Frames (v<0.25): {0}   davon mit Empfaenger-roll_deg: {1}' -f $stand.Count, $standRol.Count
    ColStats 'roll_deg (Empf.) STAND' $standRol
    if ($standRolB.Count -gt 0) { ColStats 'roll_bridge_deg STAND' $standRolB }
    if ($standImuRol.Count -gt 0) { ColStats 'imu_roll STAND' $standImuRol }
    if ($standSrc.Count -gt 0) { '   roll_src STAND: ' + (($standSrc.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / [math]::Max(1, $stand.Count)) }) -join '  ') }
    $allRol = @(); $allRolB = @(); $allImuRol = @(); $allSrc = @{}
    for ($k = 0; $k -lt $n; $k++) {
        if (-not [double]::IsNaN($d.roll_deg[$k])) { $allRol += $d.roll_deg[$k] }
        if ($names -contains 'roll_bridge_deg' -and -not [double]::IsNaN($d.roll_bridge_deg[$k])) { $allRolB += $d.roll_bridge_deg[$k] }
        if ($names -contains 'imu_roll' -and -not [double]::IsNaN($d.imu_roll[$k])) { $allImuRol += $d.imu_roll[$k] }
        if ($names -contains 'roll_src') { $x = [string]$d.str.roll_src[$k]; if ($allSrc.ContainsKey($x)) { $allSrc[$x]++ } else { $allSrc[$x] = 1 } }
    }
    ColStats 'roll_deg (Empf.) ALL' $allRol
    if ($allRolB.Count -gt 0) { ColStats 'roll_bridge_deg ALL' $allRolB }
    if ($allImuRol.Count -gt 0) { ColStats 'imu_roll ALL' $allImuRol }
    if ($allSrc.Count -gt 0) { '   roll_src ALL  : ' + (($allSrc.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { '{0} {1:N0}%' -f $_.Key, (100.0 * $_.Value / $n) }) -join '  ') }
    # attitude channels, because the published heading is 83 / 75 % "att"
    ColStats 'att_hdg_deg' $d.att_hdg_deg
    if ($names -contains 'imuhdg') { ColStats 'imuhdg' $d.imuhdg }
    if ($names -contains 'psi_att') { ColStats 'psi_att' $d.psi_att }
    if ($names -contains 'mount_deg') { ColStats 'mount_deg' $d.mount_deg }
}
