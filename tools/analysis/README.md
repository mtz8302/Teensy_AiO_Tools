# tools/analysis - Werkzeugverzeichnis (HR-Rohlogs)

Hier liegen die Werkzeuge fuer die 10-Hz-`HR,`-Zeilen der Fahrtlogs. Eine Logdatei ist
**eine** lange Zeile, Datensaetze durch `>`...`<` getrennt; der Spaltenkopf wird beim Boot
einmal gedruckt (`HR_HDR`). Nichts in diesem Verzeichnis aendert die Firmware.

Der gemeinsame Leser mappt die Spalten ueber `HR_HDR` (bzw. `HR_HDR.current.txt` fuer Logs
ohne Kopf) auf **Namen**, damit Spaltenumstellungen nicht stillschweigend falsch auswerten.

```powershell
. .\tools\analysis\HrLog.ps1
$d = Read-HrLog '2026-10-11 6-52 0 r hof bach brÃ¼cke 90 failed Gerade 21kmh verwackelt.txt'
$d.v_mps          # double[] je Spaltenname (t_ms -> $d.t)
$d.str.src        # string[] fuer src/state/rej
Stat $d.psi_deg ; Pct $d.v_mps 0.9 ; Wrap180 -190
```

**Aufruf der Skripte**: `LocalMachine`-ExecutionPolicy ist auf diesem Rechner **Restricted**,
darum immer mit Bypass (aendert nichts am System):

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\analysis\_l1010.ps1 -Filter '2026-10-11*.txt'
```

## Welche Frage -> welches Werkzeug

| Frage | Werkzeug |
|---|---|
| Was ist in einem Log ueberhaupt drin? | `survey.ps1` |
| Standardauswertung einer Fahrt (errTrack, psiDrift, Spruenge, Geschwindigkeitsbaender, Roll, Zustand) | **`_l1010.ps1 -Filter '2026-10-11*.txt'`** |
| Verlorene Grad in Kurven | `_oldturns.ps1`, `tools\heading_bridge\curve_proportionality.ps1` |
| Positionssprung: gibt es einen, welche Form, welche Ursache? | `_jumps.ps1`, `_jumpshape.ps1`, `_steps.ps1`, `_jumproll.ps1`, `_rollstep.ps1` |
| Positionssprung: Gate/Projektion/Rohdaten | `_posgate.ps1`, `pos_outlier.ps1`, `pub_stall.ps1`, `track_kink.ps1`, `projqc.ps1`, `regression_check.ps1` |
| Roll: Sprung und Weg in AOG | `roll_check.ps1`, `rollout.ps1`, `_recon2.ps1` |
| Schraeglage: wo und warum? | `_skewmap.ps1`, `skew.ps1`, `askew.ps1`, `_whybin.ps1`, `slipdiag.ps1` |
| Alle Heading-Quellen auf einer Basis | `_hsources.ps1`, `_straight.ps1`, `_vbins.ps1`, `_vbins2.ps1`, `_band57.ps1` |
| Modell / Gierrate / Radstand / Lenkwinkel-Skala | `_modelcheck.ps1`, `_scaleopt.ps1`, `_psisim.ps1`, `_kfit.ps1`, `comp.ps1`, `circles.ps1`, `runaway.ps1`, `bias_runaway.ps1`, `_spin.ps1` |
| Fix-zu-Fix-Kurs, Fensterlaenge, Ringpuffer, Lag | `_fixlen.ps1`, `_sc2.ps1`, `f2frate.ps1`, `f2fsim.ps1`, `f2ftree.ps1`, `_lag.ps1`, `fixrate.ps1` |
| Filter/Staffel/Spikes/Rauschen | `_noise.ps1`, `_sim_filters.ps1`, `_sim_stage.ps1`, `_sim_gate.ps1`, `_creep.ps1`, `spikes.ps1`, `uni_quality.ps1`, `uni_tail.ps1`, `uni_raw_split.ps1`, `detect.ps1`, `episode.ps1` |
| Sicherungen/Gates im Trockenlauf | `_qgate.ps1`, `_e12.ps1`, `_e35.ps1`, `_trace.ps1`, `_reentry.ps1`, `_devchk.ps1`, `att_gate.ps1`, `baselen.ps1`, `basfix.ps1`, `baseref.ps1`, `lenqc.ps1`, `rej_hist.ps1`, `reject_cost.ps1` |
| Rueckwaerts / K-Turn | `kturn.ps1`, `revfix.ps1`, `reverse_consistency.ps1`, `reverse_sign_check.ps1` |
| IMU | `imu_presence.ps1`, `imu_vs_gnss.ps1`, `imu_axes_check.ps1` |
| Was kommt bei AgOpenGPS an? | `_aog.ps1`, `drawn_track.ps1`, `guid_check.ps1`, `heading_to_steer.ps1`, `critical_section.ps1`, `r8_preview.ps1` |
| Offline-Simulation der Firmware auf Logs | `_livesim.ps1`, `_psisim.ps1`, `_sim_*.ps1`, `fuse.ps1`, `revfix.ps1` (echte Quellen: `tools\sim`) |
| Rohdaten eines Zeitfensters, Spalte fuer Spalte | `_dump.ps1`, `_whybin.ps1`, `HrLog.ps1` |

## Sitzungswerkzeuge (`_*.ps1`, chronologisch gewachsen)

* `_l1010.ps1` - **Standardauswertung einer Fahrt**: errTrack (Heading gegen Fahrtrichtung),
  psi-Drift, Positionsspruenge, Geschwindigkeitsbaender, Roll-Weg, Zustand/Quelle,
  die 12 schlechtesten Episoden. Aufruf: `-Filter '2026-10-11*.txt'`.
* `_l1009.ps1` - Vorgaengerkopie (nur der Log-Filter unterscheidet sich) - **ersetzt**, nicht mehr benutzen.
* `_l1009jump.ps1` / `_jump1010.ps1` - die grossen Schritte der PUBLIZIERTEN Position auflisten
  (Empfaengerfehler oder Projektionsumschaltung?).
* `_jumps.ps1` - Sprung-Diagnose: trennt drei Ursachen eines "AOG-Sprungs".
* `_jumpshape.ps1` - Form eines Sprungs: Spike / Stufe / Welle.
* `_steps.ps1` - `raw_step` (Empfaenger) gegen `pub_step` (publiziert) je Sprung.
* `_jumproll.ps1` - Sprungquelle: Roll-Aenderung vs. Projektionswechsel vs. `roll_src`.
* `_rollstep.ps1` - Roll-Sprung -> AOG-Positionssprung (Querversatz = Antennenhoehe*sin(roll)).
* `_posgate.ps1` - Trockenlauf des Positions-Gates (Toleranz = SigFac*pos_sigma + SpeedFac*v*dt + Floor).
* `_skewmap.ps1` - Orts-/Zeitkarte der Schraeglage ("an vielen Stellen schraeg").
* `_whybin.ps1` - JEDE HR-Spalte als Perzentil fuer ein Zeitfenster (zwei Fenster vergleichen).
* `_straight.ps1` - Geradeausfahrt sichtbar machen (Fehler in Kurven ist nicht das Problem).
* `_hsources.ps1` - alle Heading-Quellen auf EINER Basis: 1-m-Fix-zu-Fix-Kurs aus `lat/lon`.
* `_offset_and_turns.ps1` - A: Offset/Wahrheit `wrap(psi-travel)` auf sauberen Geraden,
  B: echte Kurven mit Clip-Zaehlern.
* `_oldturns.ps1` - formathunabhaengig: hat Zustand/Ausgabe echte Kurven "verschluckt"?
* `_fixlen.ps1` - wie genau ist ein Fix-zu-Fix-Kurs ueber B Meter (Kurslaenge waehlen).
* `_sc2.ps1` - Verfuegbarkeit + Streuung des 5-m-Positionskurses (ohne Trust-Tore).
* `_lag.ps1` - wieviel Verzoegerung fuegt unsere Kette hinzu (Kreuzkorrelation der Heading-Rate).
* `_modelcheck.ps1` - ist die Modell-Gierrate richtig? Wahrheit = Attitude-Drehrate.
* `_scaleopt.ps1` - wieviel dreht das Modell zu viel (Replay `v/wheel` gegen die Attitude).
* `_psisim.ps1` - psi offline nachrechnen mit verstellbaren Grenzen (`-Fac` = L_eff, R-Deckel, Re-Seed).
* `_kfit.ps1` - k = "Grad Lenkwinkel je Grad Roll" (Hang/Drift-Kompensation).
* `_noise.ps1` - ist Mitteln die richtige Antwort? Rauschen gegen Bias quantifizieren.
* `_sim_filters.ps1` - Simulation "0,7 alt / 0,3 neu" auf das Heading: Rauschgewinn vs. Phasenpreis.
* `_sim_stage.ps1` - Staffelfilter (alpha 0,2 bei |LW|<=4 Grad und v<=2 m/s ...) auf den echten Logs.
* `_sim_gate.ps1` - Spike-Tor (Median-3) + Staffel-alpha auf `az_out`, Wahrheit `travel`.
* `_sim_manoeuvre.ps1` - Manoever-Ausnahme am Ausgangsbegrenzer: verlorene Grad je echter Kurve.
* `_sim_trust.ps1` - Trust-Praedikat ROC + Offset-Diagnose (Wahrheit `travel`).
* `_sim_yaw.ps1` - |w_pos - w_model| Schranken + Tragefaehigkeit echter Ausfallluecken.
* `_sim_sc.ps1` - Staffelfilter und 5-m-Positionskurs im Kernband.
* `_creep.ps1` - Schleichfahrt: Flap-Beweis (`az~att` vs. Fallback), Peak-Form, Gleitmittel.
* `_band57.ps1` - Hauptarbeitsband 5-7 km/h fein: was begrenzt dort das Heading?
* `_vbins.ps1` / `_vbins2.ps1` - alles geschwindigkeitsgebinnt (0,1...2,5 m/s): psi- und az-Fehler.
* `_spin.ps1` - (A) "wegdrehen" unter Bruecke/Baum, (B) zweites Symptom 10-06.
* `_reentry.ps1` - harter Rampen-Start: Laengen der "guten Laeufe" (Wiedereintritts-Bursts).
* `_e12.ps1` - E1: Epochen mit Attitude-Ablehnung (`att_q=0`) gegen die Wahrheit.
* `_e35.ps1` - E3 adaptive Fix-zu-Fix-Basis nur geradeaus, E5 psi-Bias und falsches `rev`.
* `_qgate.ps1` - schlanker Leser nur fuer die Gate-Spalten (schnell).
* `_trace.ps1` - oeffnen die Qualitaetsparameter das Gate auch OHNE RTK?
* `_gapdump.ps1` - was macht der Lenkwinkel WAEHREND der Ausfallluecke (Bias oder echte Lenkung)?
* `_dump.ps1` - Forensik-Dump eines Zeitfensters: Lenkwinkel, beide Empfaengerheadings, Pfadkurs.
* `_aog.ps1` - was kommt bei AgOpenGPS an und woher (alle Winkel im AOG-Frame).
* `_vwas.ps1` - Lenkwinkel-Nullpunkt aus dem Event-Log (zwei Zeilen je Sekunde).
* `_whythemodel.ps1` - warum ist die Vorhersage schlecht, obwohl die Fahrt stetig ist?
* `_livesim.ps1` - Live-Sim-Wrapper (schleifenfrei, Watchdog).
* `_devchk.ps1` - Standardpruefung: nimmt ohne Argument das NEUESTE Log im Projektstamm.
* `_recon2.ps1` - `roll_src`/`roll_susp`/`imu_flags` sind String-Spalten (StrCols erweitern).
* `_probe.ps1`, `_slipchk.ps1`, `_f2fp.ps1`, `_f2fp2.ps1` - Einzeiler/Sonden ohne Kopfkommentar.

## Aeltere Werkzeuge (`a*.ps1` ... `u*.ps1`)

* `HrLog.ps1` - **gemeinsamer Leser** (Spalten ueber `HR_HDR`), `Wrap180/Wrap360/Pct/Stat`.
* `survey.ps1` - Uebersicht aller Logs: Spalten, Frames, Dauer, qf/fix-Mix, IMU, UNIHEADINGA.
* `askew.ps1` - deckt die GESAMTE Schraeglage auf (Heading, mit dem AOG rechnet, gegen die echte Fahrtrichtung).
* `skew.ps1` - WO entsteht die Schraeglage (`askew.ps1` misst nur die Summe).
* `att_gate.ps1` - warum lehnt die Bridge die Dual-Attitude ab? Beide Gates, die `baselineDevPct` lesen.
* `azcheck.ps1` - `az_out` (AOG) gegen rohe Attitude je Zustand/Quelle (im Durchreichen: az_out == att).
* `azscan.ps1` - ist `psi` = Attitude + Montage-Offset und passt sie zur Fahrtrichtung (`d1 = wrap(psi-att-90)`)?
* `azsteps.ps1` - was AOG empfaengt: Schritte von `az_out` und `roll_bridge_deg` je 100 ms gegen den Rohwert + Re-Seeds.
* `baselen.ps1` - wie gross ist der Antennenabstand WIRKLICH (nur fixQ=4).
* `baseref.ps1` - gelernte Referenzlaenge des Baseline-Gates je Log gegen den Rohbefund.
* `basfix.ps1` - Simulator fuer den Lernen/Bewerten-Block des Baseline-Gates (Kandidaten auf denselben Frames).
* `bias_runaway.ps1` - wann verlaesst `wq` die unbrauchbare Zone, welcher `bias_deg` laeuft mit, welche Scheingierrate entsteht.
* `circles.ps1` - haengt der Kreisradius bei gleichem Lenkwinkel vom Tempo ab (nur Rohdaten).
* `comp.ps1` - WER kompensiert WAS: `sc`, `vscale`, `bias`, `slip` in einem Bild.
* `crawl.ps1` - was traegt das Heading bei Schritttempo - und was passiert, wenn der Empfang weggeht?
* `critical_section.ps1` - die "kritische Sektion": lange Rechtskurve mit stetem Tempo/Roll/Heading.
* `detect.ps1` - welches Qualitaetsfeld erkennt einen Roh-Spike, welches Gate weist GUTE Attitude ab?
* `drawn_track.ps1` - die GEZEICHNETE Spur in AOG (publizierte Position) gegen den Rohfix.
* `episode.ps1` - Frame-fuer-Frame-Dump einer Episode (roh / Filter / was AOG bekommt + Qualitaetsfelder).
* `episode2.ps1` - warum zieht eine saubere Attitude `psi` nicht? Filter-Interna je Frame.
* `f2frate.ps1` - wie oft kommt ueberhaupt ein Fix-zu-Fix-Heading an?
* `f2fsim.ps1` - Fix-zu-Fix aus dem Ringpuffer (Rueckblick) - Offline-Simulation.
* `f2ftree.ps1` - Fix-zu-Fix ueber eine nach fixQ gegatete Distanz + Lenkungs-Vorhalt.
* `fixrate.ps1` - wie oft rueckt der Positionszaehler vor (die Projektion integriert nur ohne neuen Fix).
* `fuse.ps1` - Offline-Replay: beseitigen die Schritte A/B die Schraeglage?
* `guid_check.ps1` - bewegt sich das AOG-Ziel, waehrend das Heading falsch steht (`guid=1`)?
* `heading_to_steer.ps1` - erzeugt Heading-Rauschen von 1...2 Grad Lenkbewegungen?
* `imu_presence.ps1` - war eine IMU im Log, und hat ihre Gierrate das Modell getrieben?
* `imu_vs_gnss.ps1` - Roh-Attitude/Roll gegen BNO085-Gyro/Roll (urteilt die SENSOREN, nicht den Filter).
* `imu_axes_check.ps1` - ist die BNO085 als unabhaengige Referenz fuer die UM982 brauchbar?
* `kturn.ps1` - K-Turn: Wahrheit aus Rohdaten (Positionssehne 0,5 s), unabhaengig vom Flag.
* `lenqc.ps1` - ist die geloeste Baseline ein gutes Qualitaetsmass oder `hdgsd` besser?
* `offset_check.ps1` - Antennenversatz nur aus Rohdaten (Sehne 0,5 s = Pfad = Karosse + Slip).
* `pos_outlier.ps1` - Roh-Positionsausreisser (Schritte, die die Maschine nicht fahren kann).
* `projqc.ps1` - ist die Projektion eine bessere Heading-Quelle als `psi`?
* `pub_stall.ps1` - stehende publizierte Position, waehrend die Maschine faehrt.
* `r8_preview.ps1` - Trockenlauf von R8 ("das Modell darf nicht gegen eine vertraute Attitude arbeiten").
* `reftrace.ps1` - die gelernte Baseline-Referenz je Frame rekonstruieren (die ersten Frames!).
* `regression_check.ps1` - Positionspfad-Pruefung (Betreiber meldet Spruenge).
* `rej_hist.ps1` - welche Texte stehen in der `rej`-Spalte (akzeptiert: `''` vs `none` - Buildwechsel).
* `reject_cost.ps1` - was kostet eine Ablehnung (Ablehnungsgruende aufgeschluesselt).
* `reverse_consistency.ps1` - "nach dem K-Turn faehrt er schraeg": ist die gesendete Richtung die Karosserierichtung?
* `reverse_sign_check.ps1` - hat die Modell-Gierrate bei `rev=1` das richtige Vorzeichen (Wahrheit: d(att))?
* `revfix.ps1` - Replay von `updateDirectionState()`: heute vs. Fix (Re-Seed im Stand).
* `roll_check.ps1` - reagiert die Lenkung auf Rollspruenge (AOG macht daraus einen Querversatz)?
* `rollout.ps1` - welcher Roll verlaesst das Modul (nach `roll_src`) und was macht AOG daraus.
* `runaway.ps1` - "psi laeuft von einer guten Attitude weg" - was treibt das?
* `slipdiag.ps1` - woher kommt `sideSlipDeg` - Referenzfehler oder Kurven-Nachlauf?
* `spikes.ps1` - Heading-/Roll-Spikes der ROHEN UM982-Attitude (Median-5; eine stetige Kurve ist KEIN Spike).
* `track_kink.ps1` - "in der Spur ist ein Knick": die publizierte Position hat die RICHTUNG abrupt gewechselt.
* `uni_quality.ps1` - trennt die Empfaenger-eigene Qualitaet die Attitude-Spikes von sauberen Frames?
* `uni_raw_split.ps1` - die Meinung des Empfaengers: Roh-UNIHEADINGA-Dumps nach postype getrennt.
* `uni_tail.ps1` - warum das Empfaenger-Heading unruhig aussieht (`uni_hdgsd`).

## Regeln fuer neue Werkzeuge

1. Erst in dieser Liste suchen, dann erweitern (`-Filter`, `-Log`, neue Sektion).
2. Name mit `_` = Werkzeug einer Sitzung; ohne `_` = aeltere, breiter nutzbare Werkzeuge.
3. Kopfkommentar mit Datum, Frage und benutzten Spalten - er ist die Grundlage dieser Liste.

## Fallen (haben schon Zeit gekostet)

* Skripte immer mit `-ExecutionPolicy Bypass` (LocalMachine ist `Restricted`).
* **`-Filter` ist bei jedem Werkzeug anders**: `_l1010.ps1` will `'2026-10-11*.txt'` (und nimmt
  ohne Argument das neueste Log), `imu_presence.ps1` haengt selbst `.txt` an (also
  `'2026-10-11*'`), andere nehmen `-Log '<dateiname>'`. Immer den Kopfkommentar lesen.
* **Sprungzahlen** aus `_l1010.ps1` Sektion 3 sind nur nach der Schwellenkorrektur vom 10-11
  brauchbar (`allow = max(1,5*v*dt+0,15; 0,40)`).
* Spalten 1/2 (`lat/lon`) sind in aelteren Logs NICHT die publizierte Position - 98/99
  (`pub_lat/pub_lon`) benutzen. **Grund (10-02, `W2`-Spalte in HeadingBridge):** das Rohlog
  traegt `GNSSData::latitude/longitude`, PAOGI sendet `latitudeNMEA/longitudeNMEA` aus einem
  ANDEREN Parser-Pfad - eine Divergenz erreicht AOG als Positionssprung, **waehrend das Log
  perfekt aussieht** ("Knick in der Spur"). Bei `W2 != 0` ist der Logwert nicht die gesendete
  Position. Siehe Register B8.57.
* `psi_att` (Spalte 58) friert ein, wenn keine Messung laeuft - nicht als Wahrheit benutzen.
* `out_lim = 0` heisst "kein Deckel aktiv" (nicht "Deckel 0").
* **Event-Logs** (`Log virtual WAS â€¦`, Format `[zeit] INFO/STEER: â€¦`): nach dem Trenner
  `<\r><\n>` folgt ein **echtes CRLF** - jeder Teil muss `TrimStart([char]13,[char]10)` werden,
  sonst scheitern `StartsWith('[', â€¦)`-Pruefungen und es wird nur die erste Zeile gelesen
  (in `_vwas.ps1` am 10-11 gefixt, kostete 320 statt 1 gelesene Zeile).

## Archiv

* `Temp/*.ps1` (2026-09-30/10-01: `hr_timeline`, `hr_reject`, `hr_bias`, `zoom2`, `oblique`,
  `dir_check`, `uni_parse_test`) - aeltere Ad-hoc-Werkzeuge, bewusst nicht umgezogen.
* Wurzel-Dumps (`_b*.txt`, `be.txt`, `bo.txt`, `_sim*.txt`, `_virt*.txt`, `clean.txt`) sind
  Analyse- und Simulator-Ausgaben, **keine Fahrten**. Fahrten: `Log virtual WAS/heading â€¦` und
  `2026-â€¦*.txt`.
* `2027-09-7 7-51 0 eichgraben - brÃ¼cke.txt` - Jahres-Tippfehler, **bestaetigt 2026-09-07**;
  umbenannt in `2026-09-07 7-51 0 eichgraben - brÃ¼cke.txt` (aeltester Beleg der Arbeit).




## Sitzung 2026-11-09 - acht Feld-Logs (Knicklenker + Fendt): woher die unruhige Lenkung kam

| Frage | Werkzeug |
|---|---|
| Stimmen die Spaltenindizes ueberhaupt, bevor ich auswerte? | `_a1109_hdr.ps1` (vergleicht Log-`HR_HDR` mit `HR_HDR.current.txt` und zeigt, was die festen Indizes von `_l1010.ps1` treffen) |
| Grunddaten je Log (Frames, Dauer, Tempo, Spaltenzahl) | `_a1109_probe.ps1` |
| Raten von Heading/Roll/Position/Lenkung je Log | `_a1109_unruhe.ps1` |
| Zittert das Heading AUCH bei sauberer Lage? (nach att_q/qf/uni_hdgsd getrennt) | `_a1109_heading.ps1` |
| Schwingt der Roll mit der Lenkung? (Periode, Kreuzkorrelation gegen pwm/aog_tgt) | `_a1109_rollpwm.ps1` |
| Stanley gegen PP im selben Log (Haelftenvergleich, Verstaerkung) | `_a1109_stanleyp.ps1` |
| Ausreisser-Filter auf der ROH-Lage testen (med5/tor/ema, Rate UND Treue) | `_a1109_aussen.ps1` |
| Eine Variante im Host-Simulator fahren und bewerten | `_a1109_simrun.ps1` (setzt `SIM_*`, faehrt `.pio\build\sim\program.exe`, wertet das virtuelle Log aus) |
| Ein Log auf N Frames kuerzen (Replay im 30-s-Fenster) | `_a1109_cut.ps1` |
| Welcher PFAD erzeugt die Heading-Spitzen? (jede Spitze mit Fenster -3...+2 gegen die BASISRATE) | `_a1109_spitzen.ps1` |
| Was passiert BEIM UMSCHALTEN von out_snap? (out_sm/out_res/out_lim im Fenster) | `_a1109_umschalt.ps1` |
| Faellt die Lenkwinkel-Qualitaet `wq` VOR oder NACH dem Heading? (Zeitversatz, v-Baender) | `_a1109_wq.ps1` |
| Sind die gesuchten Konstanten schon aus dem Log konstruierbar? (zo_fit/zo_st/rl_allowed/rl_clip) | `_a1109_zahlen.ps1` |
| Lohnt V3? Deckel an den ECHTEN Lenkwinkel binden (heute 15-Grad-Fallback) | `_a1109_v3.ps1` |
| Lohnt Parameter-Schrauben am Fallback-Winkel? (gemessen: nein, nur die Klemmhaeufigkeit aendert sich) | `_a1109_v3param.ps1` |

**Fallen aus dieser Sitzung**

* `Get-ChildItem -Filter` mit Umlauten im Muster findet NICHTS (still leer) - Wildcards ohne
  Umlaute benutzen (`2026-11-09*bach*autosteer*`).
* `-Filter '...PP'` ohne `*` am Ende findet nichts, weil der Dateiname auf `.txt` endet.
* `IO.File::ReadAllText('relativer Pfad')` loest gegen den PowerShell-STARTORDNER auf, nicht
  gegen `Set-Location` - absolute Pfade benutzen.
* Ein Hashtable laesst sich NICHT als `-File`-Parameter uebergeben; `KEY=VALUE`-Strings nehmen.
* PowerShell 5.1 kennt kein `? :` (Ternary) - `if/else` schreiben.
* Geschwindigkeitsfilter sind Pflicht: bei Schleichfahrt (0,3 m/s) ist ein Positionskurs ueber
  1 s unbrauchbar (Treue-Zahlen werden zu Unsinn). Fuer Treue `v > 2 m/s` verwenden.
* Transportdauer ist KEIN Fehler: Wendemanover erzeugen `dHeading` von 60...150 Grad/s bei
  kleinem Median-Rest (`n05`) - erst nach `n05` und Qualitaetsklasse trennen, dann urteilen.

**Ergebnis (Zahlen in `knowledge/10_heading.md` B11.1...B11.10 und `50_roll.md` B11.11...B11.14)**

* Das Heading zittert auch bei `att_q=1`/`qf=4`/`uni_hdgsd<=1` (p90 9 Grad/s, 53 % der Frames
  ueber 1 Grad/s) - der LIVE-Durchgriff reicht die Roh-Lage durch (`src=att` 83 %).
* AOG verstaerkt das (Lenksoll p90 13 -> 24 bei zittrigem Heading); PP halbiert die Lenkarbeit.
* **Median-5 auf der Roh-Lage** senkt die Rate um 59 % OHNE Treueverlust.
* Glaettung auf der Ausgabe (Boxcar 300->900 ms) senkt p90, laesst p99 unberuehrt; ein harter
  Zaun senkt die Rate und ruiniert die Treue (p95 8,6 -> 30,8 Grad).
* Der **Roll schwingt im STAND** (max 3,8...7,0 Grad) - Artefakt der Dual-Loesung, nicht das
  Fahrwerk, und NICHT vom PWM getrieben (Kreuzkorrelation r <= 0,16).
### Replay-Ergebnis 2026-11-09: beide Eingriffe zeigen im Gesamtsystem KEINEN Gewinn

Die Sim-Kopie hat zwei Experimente, beide per Env abschaltbar (Default = aus, also
unveraendertes Verhalten): `SIM_HDG_MED=N` (Median-Fenster auf der Roh-Lage, VOR allen Gates)
und `SIM_ROLL_GATE=1` (Roll-Gate auf der Baseline-Laenge `uniLengthM`).

Gefahren auf `_a1109_base.txt` (3000 Frames, PP-Log), Sim-Baseline als Bezug:

| Variante | Rate p50 | Rate p90 | Rate p99 | max | >1/s | Treue sd | Roll min..max |
|---|---|---|---|---|---|---|---|
| A baseline | 3,0 | 11,0 | 29,0 | 86 | 76,0 % | 9,65 | -7,7..5,7 |
| B `SIM_HDG_MED=5` | 3,0 | **10,0** | **29,0** | 63 | 74,0 % | 8,96 | -7,7..5,7 |
| C `SIM_ROLL_GATE=1` | 3,0 | 11,0 | 29,0 | 86 | 75,6 % | 9,65 | -7,7..5,7 |
| D beide | 3,0 | 10,0 | 29,0 | 63 | 74,0 % | 8,96 | -7,7..5,7 |

**Lehre (wichtiger als das Ergebnis):**

* Die Rohdaten-Rechnung (`_a1109_aussen.ps1`) hatte fuer med5 **-59 %** bei der Rate p90
  vorhergesagt. Im Replay bleiben davon **1 von 11 Grad/s**. Der Grund: die Ausgabe ist NICHT die
  Roh-Lage - sie laeuft durch Ring/Projektion/psi/Vorhalt. Eine Filterstudie auf den Rohdaten
  u Schaetzt den Systemgewinn systematisch zu optimistisch.
* **Die p99-Spitzen (29 Grad/s) entstehen in der Bridge, nicht in der Rohmessung** - sonst haette
  der Median sie entfernt. Verdacht: Umschaltung/Re-Seed/Umbasierung. Das ist die naechste
  Messung (Spitzen mit `src`/`state`-Wechsel korrelieren), NICHT die naechste Code-Aenderung.
* `SIM_ROLL_GATE=1` aendert **gar nichts** (Roll identisch in allen Varianten). Also greift der
  Zweig im Replay nicht - vermutlich ist `uniLengthM` im Stub leer oder der Dual-Zweig laeuft
  ueber einen anderen Pfad. **Vor jedem Einbau klaeren** (Debug-Ausgabe), nicht blind bauen.