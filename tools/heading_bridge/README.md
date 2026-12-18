# Heading/Roll fall-back analysis tooling

Scripts used for the measurements in `knowledge/heading_bridge_concept.md`.
They read the `HBUF` CSV dumps that `HeadingMonitor` writes to the USB serial
console (480 samples x 10 Hz = 48 s ring buffer, emitted in blocks of
`HBUF_HDR` + `HBUF,...` lines, delimiter is the literal 7 characters `<\r><\n>`).

Workflow (PowerShell, no Python needed on this machine):

```powershell
# 1. cut a log file's HBUF blocks into one CSV with ABSOLUTE timestamps
& .\extract_hbuf.ps1 -Path ".\Log virtual WAS 2026-09-21 19-50 holperstrecke unter Bäumen AugustHild.txt" `
                     -OutCsv "$env:TEMP\baeume.csv"

# 2. long-horizon comparison of the candidate models (freeze / kinematic / COG /
#    fusion with wheel-angle bias state). -Reff 1e9 disables the attitude
#    measurement, i.e. simulates a permanent heading loss.
& .\fit_and_compare.ps1 -Csv "$env:TEMP\baeume.csv" -Leff 2.95

# 3. effective wheelbase L_eff by total-least-squares fit (OLS is biased low
#    because the VWAS angle is itself noisy)
& .\fit_leff.ps1 -Csv "$env:TEMP\baeume.csv" -T 1.0 -MaxStepDeg 5

# 4. replay of the plausibility gates for the ATTITUDE: detection rate and what
#    gets rejected
& .\validate_gate.ps1 -Csv "$env:TEMP\baeume.csv"

# 5. replay of the POSITION gate (step/spike test + window straightness) and its
#    effect on the fix-to-fix direction, measured against the COG
& .\validate_position_gate.ps1 -Csv "$env:TEMP\baeume.csv"
```

# 6. maximum steering angle from the tightest circle actually driven, and - the one
#    thing the AgOpenGPS wizard does not give - the factor between the angle the VWAS
#    reported and the angle the geometry requires on that same circle
& .\steering_angle_from_circle.ps1 -Log ".\log 2026-09-23 20-19.txt" -WheelbaseM 2.14

# 6b. the same tool as a wheel angle SCALE/OFFSET measurement (2026-09-27). It prints
#     L_implied = R*tan(wheel) per wheel angle bin and fits
#         omega = v * tan(k*delta + b) / L      (k = scale, b = offset, both free)
#     over the informed range |wheel| 8...45 deg with consistent sign:
#       constant L_implied across bins => pure scale error in the wheel angle
#       L_implied rising with the angle => offset / steering play
#       L_implied  ~ wheelbase         => the model is consistent and may be trusted
#     -MinHeadingQ/-MinSats/-MaxSigmaDeg gate the RECEPTION QUALITY over the whole
#     window (0 = off). The criterion is -MinHeadingQ (column 8: 0 no solution, 4 fixed,
#     5 float), i.e. the moving baseline has to be RTK fixed. Without any gate the
#     tightest circles of a tree drive returned implied wheelbases of 1.0...4.8 m for a
#     2.14 m machine - the outliers were bad-heading frames, not a wheel angle problem.
#     Do NOT gate on the satellite COUNT (operator correction 2026-09-27: it is not a
#     quality measure - it stayed at 14...20 under trees while the solution degraded) and
#     not on sigma (column 13 is the bridge's OWN, deliberately inflated estimate).
& .\steering_angle_from_circle.ps1 -Log ".\2026-09-27 9-42 Bäume- brücke schnell.txt" -ForwardOnly -MinHeadingQ 4

# 7. the MODEL GATE replay: here the gate LIMITS come from (run from the repo root,
#    the script picks the newest log matching -Filter). It compares the heading change
#    the receiver reports over a short window against the kinematics and prints
#      dev percentiles on RTK-fixed vs non-RTK windows, and
#   the false-alarm / detection table over floor and band.
#    Pass the applied model: -K 1.0 -B 0.0 (what the firmware uses while
#    applyLearnedSteerScale stays false), or the fitted value to see the difference.
powershell -NoProfile -ExecutionPolicy Bypass -File .\gate_sweep.ps1 -Filter '*9-42*' -K 1.0 -B 0.0 -Win 3

# 8. two checks that were used to reject hypotheses (both from the repo root):
#    - hdg_update_rate.ps1: is the heading HELD between fixes? (during turns 0 % of the
#      100 ms steps were exactly zero -> no, so a window chord is not biased that way)
#    - scale_deriv.ps1: the operator's DIFFERENTIAL estimator
#      k = L*d(omega)/(v*d(delta)) on its own - it is bias free but noise limited
#      without a gyro (this machine has no IMU: imu_rate was 0.0 in every 2026-09-27 log)
powershell -NoProfile -ExecutionPolicy Bypass -File .\hdg_update_rate.ps1 -Filter '*9-42*'
powershell -NoProfile -ExecutionPolicy Bypass -File .\scale_deriv.ps1 -Filter '*9-42*' -MinDeltaWheel 2.0
```

Notes

* A frame is treated as an "attitude artefact" when the vehicle heading jumps by
  more than 5 deg per 100 ms; a position "step" is a spike when it exceeds the
  distance the machine could have travelled plus the noise floor.
* `extract_hbuf.ps1` can only use blocks whose `HPR buffer dump starting: N lines,
  last sample at t=...` line is inside the captured log window; blocks that began
  before it are counted as "orphan-blocks skipped".
* The `MountOffsetDeg` default is -90 (AgOpenGPS sign convention: body = received +
  value). The real value of a machine is the negative of the `mnt` column.

## The `HR` raw frames (10 Hz, `lib/aio_navigation/HeadingBridge.cpp`)

`HR` needs no dumps and no extraction - the module writes it straight to USB, one
line per 100 ms, with `<\r><\n>` as the textual line ending when the log came from
a serial monitor (see `v4_fixrate.ps1`, which splits on both forms).

`az_out` is NOT the body heading: it is `psi - dualHeadingOffsetDeg`, i.e. exactly the
value AgOpenGPS expects, because AOG itself computes `body = received + offset` with the
same number. Measured on the 2026-09-27 drives: `psi` follows the position-derived
direction of travel within 2...4 deg, `az_out` is that minus ~90 deg. Use `psi` (column
12) as the body heading when analysing, and `az_out` only to check the smoothing.

Columns, 1-based: `t_ms, lat, lon, v, cog, att_hdg, roll, qf, sats, fixQ,
wheel, psi, sigma, bias, src, state, f2f, proj_ctk, proj_rng, proj_along,
proj_r, mount, sc, slip, baseline, base_dev, rej, pf, gap_ms, vscale,`
then (since 2026-09-23) `proj_upd, fix_cnt, pos_age_ms, sc_n, sc_spread, vsc_n,` and
`rev, dirchg, dirdev` (direction of travel: reversing, direction change in progress,
filtered angle heading <-> travel), then `dirref_m, dirsigma_m, posfall, posfall_m,
imu_rate, imu_bias, imu_hdg, imu_hdg_off, roll_bridge_deg, az_out, aog_tgt_deg, pwm,
guid` (2026-09-25/27), and since 2026-09-27 `sc_b` (the wheel angle offset the model
APPLIES - 0 unless the wheel angle reliability is low), `mdev` (the model gate's last
window deviation in degrees), `mgate` (1 while the model gate holds R elevated) and since
2026-09-28 `yr` (the yaw rate the MODEL used, deg/s), `wq` (wheel angle reliability
0...100; -1 = not reported, 100 = physical analog/CAN WAS, 0 = the VWAS zero was never
learned) and `hdop` (the criterion the position/path measurement is gated on, so far only
visible as the `pf` counter). HR is 59 columns.

The last six exist to make the 2026-09-23 finding impossible to miss again:
the forward projection resynchronised only once per drive while the fixes arrived
at 10 Hz, because two consumers shared one `lastPosStamp` and the fix-to-fix window
consumed it before the projection could see it. `proj_upd/s` versus `fix_cnt/s` is
the direct check - they have to match while driving and the position is fresh.
* Windows PowerShell blocks unsigned `.ps1` execution; run the scripts with
  `& ([scriptblock]::Create((Get-Content -Raw .\fit_leff.ps1))) -Csv ...` or set
  the execution policy for the session.

## Column count and the P1 columns (2026-09-30)

The list above stops at 59 columns; the header printed at boot (`HR_HDR`, see
`HeadingBridge.cpp`) is the authoritative, current list. Since the single-antenna build
(2026-09-29) there are 81 columns, and since the P1 build (2026-09-30) 83:

* 60...69 (2026-09-29): `psi_att, innov, gain, meas, travel, raw_step, pub_step, publim,
  hdg_res, dir_veto`
* 70...81 (2026-09-29): `psi_imu, imu_flags, imu_age_ms, imu_q, imu_hdg_raw, imu_roll,
  vwas_hsrc, roll_src, cog_ok, travel_wit, nav, gps_flags`
* 82/83 (P1, 2026-09-30): `roll_susp` (the frame was accepted although `|roll|` was outside the
  envelope, because the VTG course confirmed the heading - the roll output holds) and
  `yaw_zeroed` (the kinematic yaw rate was NOT used because the VWAS wheel quality is below
  `wheelQualityLowPct`; `yr` then reads 0 and `sigma_deg` rises).
* 84...87 (P2, 2026-09-30): `rl_allowed` (deg/s, the rate bound the measurement correction was
  clipped to), `rl_clip` (1 = it had to clip), `rl_path` (deg/s, the part of the bound that came
  from an accepted fix-to-fix turn) and `meas_r` (deg, the measurement noise R actually used -
  shows the COG 1/v damping and the adaptive estimate).
* 88...92 (2026-10-01): the Unicore **UNIHEADINGA** log, parsed in
  `GNSSProcessor::parseUniHeadingZeroCopy()`: `uni_len` (m, the receiver's own baseline
  length), `uni_hdg` (deg), `uni_pitch` (deg, baseline elevation = body roll with the
  crosswise mount), `uni_hdgsd`, `uni_ptchsd` (deg, the receiver's own standard
  deviations). Since 2026-10-02 they are read by `HeadingBridge::attitudeQualityNow()`
  (`uniHdgSdGoodDeg` / `uniHdgSdBadDeg` / `baselineTolPct`) and decide whether an epoch may
  SNAP or is rate-limited on the way to AgOpenGPS - they are no longer diagnostics only.
  A line of all zeros together with `uni_len = 0` means the receiver sent the log while it
  had `INSUFFICIENT_OBS`, i.e. the sentence arrives but the solution does not exist.
  HR is now 102 columns.
  The raw (unclipped) filter gain needs NO extra column: `K1 = sigma^2 / (sigma^2 + meas_r^2)`
  from the existing `sigma` (col 13) and `meas_r` - so the log can tell "the gain was simply low"
  apart from "the limiter clipped" (`gain` col 62 is the EFFECTIVE fraction since P2).

`make_synthetic_p2.ps1` builds a synthetic 87-column log from a real one (it appends the P1 and P2
columns with an injected pattern), so a parser change can be validated WITHOUT a new drive:

    powershell -NoProfile -File tools\heading_bridge\make_synthetic_p2.ps1
    powershell -NoProfile -File tools\heading_bridge\jump_diagnosis.ps1 -Filter 'log 2026-09-30 synthetic*'

`limiter_check.ps1` prints the characteristic of the P2 rate limit as BUILT (allowed rate and the
step per 100 ms for straight/turn/low-wheel-quality cases) plus how long a genuinely wrong state
needs to catch up with and without the 1 s persistence - no log needed:

    powershell -NoProfile -File tools\heading_bridge\limiter_check.ps1

`jump_diagnosis.ps1` reports both (`P1: roll_susp ... yaw_zeroed ...`) and still reads older logs
unchanged. `p1_whatif.ps1` answers "would the P1 changes have helped?" for any log, offline and
without a new drive: it judges every `rollEnv` run against the VTG course and the position chord
(`HEADING OK` / `heading BAD`) and replays the `wq`-low phases with `yaw = 0`:

    powershell -NoProfile -File tools\heading_bridge\p1_whatif.ps1 -Log '2026-09-30 6-44 Halle 2x.txt'

`p4_analysis.ps1` answers the four follow-up questions of 2026-09-30 offline: the blind phases from
the start (4.2), the VTG course error and the jitter it causes per SPEED bin (4.3) and the
confusion matrix of the bad-heading heuristic against the position truth (4.4):

    powershell -NoProfile -File tools\heading_bridge\p4_analysis.ps1 -Log '2026-09-30 6-41 Brücke schnell langsam.txt'

`jitter_path_ref.ps1` is the CORRECT jitter measure (2026-09-30): **jitter = a heading rotation the
PATH does not show**, `|headRate - pathRate|`, with the turn rate of the position chord as the
reference - so a real turn is not counted as jitter and the antenna lever-arm term cancels. It also
reports what AOG really receives (`az_out`, including the rate lead) versus psi:

    powershell -NoProfile -File tools\heading_bridge\jitter_path_ref.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt'

`jitter_attribution.ps1` is the earlier, WEAKER version: its class table counts `|d psi|` per 100 ms,
which cannot tell jitter from a turn (the trees burst it flags is a real ~100 deg turn). Use it only
for its section C (per-frame `gain`/`innov`/`mdev`/`mgate` of the frames that moved psi, plus the
truth columns telling a real turn from a burst).

`straight_twitch.ps1` answers the operator's twitch question (2026-09-30): only straight driving
(|path turn rate| <= 5 deg/s, |wheel| <= 5 deg = the wheel standing still), the 100 ms steps of
`az_out` (what AgOpenGPS integrates) and the excess over what the path turn explains, grouped by
`guid` (is a control loop even possible?) and by `wq` (does P1b apply?):

    powershell -NoProfile -File tools\heading_bridge\straight_twitch.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt' -MinV 1.0

`lead_check.ps1` isolates the RATE LEAD: frames where `az_out` moved (up to 3 deg) while psi did not
and the wheel stood still - the output smoothing's residual cap and the model yaw rate, i.e. the
twitch AOG sees although the heading itself was calm:

    powershell -NoProfile -File tools\heading_bridge\lead_check.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt' -T0 140 -T1 175

`find_stops_turns.ps1` locates stops (v < 0.15 m/s for >= 3 s) and half circles (|d Cog| > 120 deg in
15 s) with the heading, wheel angle, model yaw and guidance flag - the fastest way to find the phase
the operator describes:

    powershell -NoProfile -File tools\heading_bridge\find_stops_turns.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt'

`curve_proportionality.ps1` tests the wheel-angle <-> yaw-rate relation on TRUSTED frames: reports
`k = omega_path / (v*tan(wheel)/L)` (1.00 = the geometry fits), the model rate against the path rate,
the body-vs-path offset in curves and a lever-arm sweep. It answers "may the model judge the heading
in curves?" and "why are the truth checks restricted to straight sections?": in curves the antenna's
body heading differs from its path direction by `atan(omega*a/v)` (~15 deg here, arm ~1.8 m), and the
model currently over-turns by 1.4...2.6x (so the model can NOT be the reference in curves until the
wheel-angle chain is right):

    powershell -NoProfile -File tools\heading_bridge\curve_proportionality.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt'

`gate_wouldfire.ps1` replays the firmware's own model-gate criterion (`|measChange - modelChange| >
max(gateFloorDeg, gateBandPct*|M|)`, 300 ms window) on a log and compares three wheel-angle variants
(as logged, cpd corrected, cpd + scale). It answers "does a correct cpd make the gate grip?" - result
on the 2026-09-30 logs: under the trees NO (51.1 -> 50.9 % of the noise windows, because a straight
line predicts ~0 turn in every variant), in real turns YES (18.1 -> 11.7 % false firing):

    powershell -NoProfile -File tools\heading_bridge\gate_wouldfire.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt'

`filter_compare.ps1` is the HEAD-TO-HEAD of filter proposals on one log (2026-09-30): a plain moving
average, a wheel/speed-weighted average, the physical RATE LIMIT (`v*tan(wheel+2deg)/L + margin`,
optionally raised by the accepted path turn), a version with persistence, and the firmware-style gate
- all filtering the receiver's own attitude and judged by the AOG-relevant metrics
TWITCH (steps > 1.5 deg per 100 ms on straight driving), FOLLOW (turn rate ratio) and SWALLOW
(turn frames with a standing estimate). Result: averaging is WORSE, the rate limit is 3...12x better:

    powershell -NoProfile -File tools\heading_bridge\filter_compare.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt'

`spike_shape.ps1` measures the SHAPE of the heading peaks - the decisive question for the filter
design: single-frame spike (comes and goes) or ramp/step (builds up and stays). `-Field az` judges
`az_out` (what AOG receives), `-Field att` the raw receiver heading; `-AcceptedOnly` hides the
incoming garbage (the 150 deg HPR flips). It prints each peak with the two frames before/after, the
level shift before-vs-after and the run length. Result on the 2026-09-30 logs: in `az_out` **21 of 22
peaks are single-frame** - so a rate limiter is the right instrument:

    powershell -NoProfile -File tools\heading_bridge\spike_shape.ps1 -Log '2026-09-30 6-36 Bäume schnell langsam autosteer schleichfahrt.txt' -Field az

`az_peaks_by_src.ps1` counts the `az_out` peaks per log and splits them by the SOURCE that drove psi
(the source of the jitter) with speed and run-length distribution - it showed that the slow-phase
jitter comes mostly from OUR OWN `cog` fall-back (Start log 10 of 10 peaks at v p50 1.2 m/s), while
`Halle 2x` is dominated by the raw attitude:

    powershell -NoProfile -File tools\heading_bridge\az_peaks_by_src.ps1 -Filter '2026-09-30*'

