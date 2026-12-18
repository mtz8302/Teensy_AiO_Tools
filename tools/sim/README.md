# tools/sim - Host-Simulator: echte Quellen, virtuelle Fahrt, live nach AgOpenGPS

**Zweck**: jede Aenderung am Heading-/Positionspfad **vor** dem Feldtest auf einem echten
Fahrtlog nachvollziehbar machen - und das Ergebnis **live in AgOpenGPS/AgIO** sehen.
Jeder Schritt wird so verifiziert: messen -> aendern -> im Sim denselben Log fahren ->
virtuelles Log und AOG-Anzeige vergleichen -> erst dann Feldprobe.
Ausfuehrliches Konzept: `knowledge/simulator_concept_2026-10-11.md` (§1...§17).

## Was hier echt ist - und was nicht

* **ECHT**: `src/HeadingBridge.cpp`, `src/PositionHistory.cpp`, **`src/PositionHistoryService.cpp`**
  (10-13: der Ring wird ausschliesslich HIER gefuellt - fehlte er im Sim, war der Ring LEER und
  jede ringbasierte Logik, z. B. `updatePathFromRing` und die B-Kette `updatePathChord`, konnte
  NIE feuern; gemessen: `pc_ok` blieb in allen Zustand-B-Frames 0) **und `src/WheelAngleFusion.cpp`**
  sind **Kopien der Firmware-Quellen** und werden unveraendert mitgebaut und ausgefuehrt.
  Geaendert wird immer die Firmware, danach die Kopie nachziehen. Der VWAS laeuft seit 10-11 mit
  (`stubs/motor_stub.h` spielt den Encoder ein: `counts = Winkel*cpd` aus dem Log) - damit replayt
  eine echte Fahrt die ganze Kette Encoder -> VWAS -> wheel angle -> Bridge.
  **Achtung (10-11 gemessen!):** der Sim-`Serial` ist ein **NO-OP** (`stubs/arduino_compat.h`) -
  die virtuelle HR-Zeile schreibt **`hr_writer.h` mit einer EIGENEN Kopie des Formats**. Eine
  Aenderung an der HR-Zeile der Firmware (neue Spalten!) wirkt daher **NICHT** automatisch im
  Sim; ohne Nachziehen in `hr_writer.h` schreibt der Sim still das alte Format und alle
  Sim-Zahlen sind stillschweigend veraltet. Ebenso nennt `hr_reader.h` Spalten-**Indizes** fuer
  die Eingangsseite - beim Anhaengen hinten unkritisch, beim Umsortieren toedlich.
* **STUBS**: alles andere (GNSS/IMU/NAV/PGN/Config/EventLogger/Arduino) liegt in `stubs/`.
  Abhaengigkeits-Inventar: Konzept §8.
  **HARTE REGEL (10-11, teuer gelernt - Register B7.31): EINE Definition je Typ!**
  Die Dateien `stubs/*_stub.h` duerfen Typen NICHT selbst definieren, sondern nur
  `#include "<Typ>.h"` machen. Grund: zwei Definitionen derselben Klasse in einem Programm
  sind eine ODR-Verletzung - jede Uebersetzungseinheit bekommt dann ihr EIGENES Layout.
  Genau das passierte mit `GNSSProcessor`/`GNSSData` (120 vs 128 Byte, weil `insPitch`/
  `insRoll` nur in einer Fassung standen): die Bridge las `headingQuality` 8 Byte daneben
  (Wert 72 = ASCII 'H') und verwarf JEDEN Lageframe mit "qf" - es sah tagelang nach einem
  VWAS- oder Bridge-Fehler aus, war aber ein Sim-Stub-Duplikat. Gleiche Paare geprueft und
  entschaerft: `config_stub.h` -> `ConfigManager.h`, `imu_stub.h` -> `IMUProcessor.h`.
* Warum Kopien unter `src/`: die Firmware inkludiert Nachbarn mit Anfuehrungszeichen; im
  Firmware-Verzeichnis wuerde der Simulator die echten Nachbarn ziehen statt der Stubs.

## Bauen und starten

```powershell
pio run -e sim                                             # bauen
.\.pio\build\sim\program.exe "<log>.txt" _virt.txt 127.0.0.1 rt
```

Argumente: `<log>` (Replay-Quelle) · `_virt.txt` (Ziel des virtuellen Logs) · `<zielIp>`
(Default 127.0.0.1) · `rt`/`realtime` (Echtzeit-Takt) · **`nofeed`** (KEIN AOG-Feed -> Replay so
schnell wie die CPU erlaubt, gemessen ~16x: ~10 s fuer 155 s Log; fuer Regression/Batch) ·
`dialog` (Stop-Dialogbox) · `noagio` (kein AgIO-Watchdog).
Umgebungsvariablen: `SIM_RT=1`, **`SIM_NOFEED=1`**, `SIM_DIALOG=1`, `SIM_AGIO_GRACE=<s>`,
`SIM_AGIO_NAME=<exe>`, `SIM_LISTEN8888=1`.
Fehlerinjektion/Diagnose (10-11):
* **`SIM_LOG=1`** - die Firmware-`LOG_*`-Zeilen auf stdout. Der Stub war ein No-Op, deshalb war
  im Sim bisher KEINE Firmware-Warnung sichtbar (z. B. die Referenzpruefung des HeadingBridge).
* **`SIM_BASE_M=<m>`** - die vom Empfaenger geloeste Baseline-Laenge ueberschreiben, um die
  aktive Referenzpruefung zu testen (0,852 gegen die feste 0,711 m => Warnung + Flag).
* **VWAS-Nullpunkt**: `SIM_VWAS_ZERO=<Grad>`, `SIM_VWAS_ZERO_AT=<s>`, `SIM_VWAS_DRIFT=<Grad/s>`,
  `SIM_VWAS_DRIFT_UNTIL=<s>`, `SIM_VWAS_GUID=0|1` (Guidance erzwingen), `SIM_VWAS_TRIM_OFF=1`
  (Bridge rechnet ohne den Beobachter-Trim).

## Netzwerk (gemessene Fakten, Konzept §15)

* **Senden**: `$PAOGI` an `<zielIp>:9999` - das ist AgIOs Empfangsport -, **10 Hz** wie die
  Firmware, `speedKnots` gesetzt (sonst zeigt AOG keine Geschwindigkeit).
* **8888 wird NICHT gebunden**: in AgOpenGPS v6 laeuft der Link AgIO <-> AOG selbst ueber
  UDP 8888 auf dem Loopback - ein Bind hier nimmt AOG den GPS-Eingang. Nur mit
  `SIM_LISTEN8888=1` wird gebunden (zum Mitschneiden/Lernen der Gegenstelle).
* Die Feldreihenfolge von `$PAOGI` ist 1:1 aus `NAVProcessor.cpp` uebernommen (`aog_udp.h`).

## Stoppen (Konzept §17)

`ESC`/`q` · Strg+C · Datei `sim_stop.flag` anlegen · AgIO beendet (Watchdog, Karenz 5 s,
`SIM_AGIO_GRACE`) · Dialogbox "Abbrechen". Die Startzeile nennt die aktiven Wege.

## Pruef-Ablauf (der eigentliche Zweck)

1. **Messen**: `_l1010.ps1 -Filter '<log>'` (Ist-Zustand als Zahl notieren).
2. **Aendern**: Firmware, danach `src/HeadingBridge.cpp` (+ ggf. `PositionHistory.cpp`) nachziehen.
3. **Replay**: `pio run -e sim`, denselben Log fahren, virtuelles Log gegen die
   Firmware-Ausgabe und die neue Zahl vergleichen.
4. **Ansehen**: live in AOG (Spur, Schraeglage, Spruenge, Roll).
5. **Festschreiben**: Ergebnis + Zahl in `knowledge/00_ueberblick.md`, erst dann Feldprobe.

Der Eichlauf (Konzept §13) zeigt, dass der Sim die Firmware-Ausgabe reproduziert; die
verbleibenden Abweichungen sind Harness-Effekte und dort benannt.

## Dateien

| Datei | Zweck |
|---|---|
| `main.cpp` | Replay-Schleife, 100-Hz-Takt an der Log-Zeitachse, PAOGI-Sender, Statuszeilen |
| `src/` | **Kopien** der echten Quellen (HeadingBridge, PositionHistory) |
| `stubs/` | Ersatz fuer alles Nicht-Nachgebildete |
| `hr_reader.h` | liest echte Logs (`>`...`<`, eine Zeile je Fahrt) |
| `hr_writer.h` | schreibt ein Log im 114-Spalten-Format (drop-in) - **bei jeder HR-Zeilen-Aenderung mitziehen!** |
| `aog_udp.h` | `$PAOGI`-Sender, Ports, Gegenstellen-Lernen |
| `sim_stop.h` | die fuenf Stop-Wege |
| `tmp/` | Wegwerf-Sonden, **nicht** im Build |

## Compiler (2026-11-09 gefunden, war der Grund fuer "g++ nicht gefunden")

Der Host-Build braucht einen x86-Compiler AUSSERHALB von PlatformIO. Auf diesem Rechner:

```
C:\Treiber und Software\w64devkit\bin\g++.EXE      (GCC 16.2.0)
```

`pio run -e sim` findet ihn nur, wenn dieser Ordner im PATH liegt:

```powershell
$env:PATH = 'C:\Treiber und Software\w64devkit\bin;' + $env:PATH
& "$env:USERPROFILE\.platformio\penv\Scripts\pio.exe" run -e sim      # 10 s inkrementell
```

Es gibt KEIN `toolchain-gccmingw32`-Paket mehr im PlatformIO-Index
(`pkg install -g -p toolchain-gccmingw32` -> UnknownPackageError). Der Pfad steht auch in
`.pio\build\sim\.sconsign311.dblite` (Strings enthalten den vollen Compilerpfad) - das ist der
schnellste Weg, ihn wiederzufinden, wenn er mal wieder "fehlt".

## Varianten ohne Rebuild (2026-11-09 gemessen)

`SIM_OUT_MA_MS` (Boxcar), `SIM_OUT_RESID_FACTOR`, `SIM_FENCE_K`, `SIM_FENCE_OPEN`, `SIM_A10_OFF`,
`SIM_LEAD_ANY`, `SIM_ART_TAU/_K/_AVG_N/_BOUND/_APPLY`, `SIM_VEH_TYPE`, `SIM_WHEELBASE`,
`SIM_ANT_PIVOT`, `SIM_MAX_STEER`, `SIM_BASE_M`, `SIM_BASE_REF_M`, `SIM_DUAL_OFFSET`,
`SIM_VWAS_*`, `SIM_HR_OUT`, `SIM_LOG`.

Replay-Geschwindigkeit: **3000 Frames in 3 s** (~100x Echtzeit, nicht 16x), ein 690-s-Log
laeuft also in ~7 s - das passt in ein Kommandofenster.

**EICHUNG (11-09): der Sim weicht vom Feldlog ab.** Auf demselben Abschnitt:
geloggtes `az_out` Rate p50 1,0 / p90 5,0 Grad/s, Sim-Baseline 3,0 / 11,0. Ursache sind die
Config-Defaults im Stub gegen die EEPROM-Werte des Fahrzeugs. **Varianten deshalb nur RELATIV
gegen die Sim-Baseline vergleichen, nie absolut gegen das Feldlog.**