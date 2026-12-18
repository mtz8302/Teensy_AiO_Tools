# Fahrgassen (Tramlines) auf der AiO Section Control

Stand: 2026-12-14 · Basis `42a5b7a` (BoardInventory) · Firmware AiO v26.5.1

## Kurzfassung

Die Zuordnung der Fahrgassen-Bits (Tram Right / Tram Left) auf die 6
Section-Ausgaenge der AiO-Platine kommt **aus AgOpenGPS selbst** - ueber die
Pin-Konfiguration (PGN 236, Dialog "Relay/Pin Config"). Ein eigenes Mapping im
Webinterface ist dafuer nicht noetig und wurde bewusst nicht gebaut.

Die Firmware wertet PGN 236 bereits aus:

```
AgOpenGPS Relay/Pin Config (Pin 1..6)
        -> PGN 236 (0xEC), 24 Byte
        -> MachineProcessor::handlePGN236()
        -> pinConfig.pinFunction[1..6] = SEC1..SEC6
        -> EEPROM (Magic 0xAA55 @ MACHINE_CONFIG_ADDR+50 = 550)

AgOpenGPS Tram-Bits (PGN 239 Byte 8, Bit0=rechts, Bit1=links)
        -> MachineProcessor::handlePGN239() -> machineState.tramline
        -> updateFunctionStates(): Funktion 19 = Tram Right, 20 = Tram Left
        -> updateMachineOutputs(): SECx folgt Funktion 19/20
```

## AgOpenGPS-Quellen (belegt im mitgelieferten SourceCode_AgOpenGPS)

| Was | Ort |
|---|---|
| Funktionsliste der Pin-Auswahl: `-`, `Section 1..16`, `Hyd Up`, `Hyd Down`, `Tram Right`, `Tram Left`, `Geo Stop` (Kommentar `//19 tram right and 20 tram left`) | `GPS/Forms/Settings/ConfigModule.Designer.cs` (`tabRelay_Enter`) |
| UI-Labels `Pin 1` .. `Pin 24` | `GPS/Forms/Settings/FormConfig.Designer.cs` (`label123`..`label146`) |
| PGN 236: Laenge 24, `pin0` = Payload-Byte 0 ... `pin23` = Payload-Byte 23 | `GPS/Forms/PGN.Designer.cs` (`CPGN_EC`) |
| Senden der Pin-Config: `SendRelaySettingsToMachineModule()` aus `setRelay_pinConfig` | `GPS/Forms/FormGPS.cs:1546` |
| Automatisches Senden beim Laden von Vehicle/Tool | `GPS/Forms/Profiles/FormLoadVehicleTool.cs:436, 572` |
| Tram-Bits: `controlByte` Bit 0 = rechts, Bit 1 = links | `GPS/Classes/CTram.cs`, `GPS/Forms/OpenGL.Designer.cs:1021-1022`, `GPS/Forms/Sections.Designer.cs:525` |

AOG sendet PGN 236 nicht dauerhaft, aber beim Laden eines Fahrzeug-/Werkzeug-
Profils und per "Send"-Button. Die Firmware speichert die Zuordnung in EEPROM,
sie bleibt also auch ohne erneutes Senden erhalten.

## Zuordnung AOG-Pin -> AiO-Ausgang

Die 24 AOG-Pins werden in `pinConfig.pinFunction[1..24]` uebernommen. Auf der
AiO existieren physisch nur 6 Section-Ausgaenge:

| AOG-Pin (UI) | `pinConfig`-Index | AiO-Ausgang | PCA9685-Pin (0x44) |
|---|---|---|---|
| Pin 1 | 1 | SEC1 | 0 |
| Pin 2 | 2 | SEC2 | 1 |
| Pin 3 | 3 | SEC3 | 4 |
| Pin 4 | 4 | SEC4 | 5 |
| Pin 5 | 5 | SEC5 | 10 |
| Pin 6 | 6 | SEC6 | 9 |
| Pin 7..24 | 7..24 | - (kein Ausgang) | - (nur EEPROM) |

Beispiel: **Pin 5 = Tram Right** und **Pin 6 = Tram Left** -> SEC1..4 bleiben
normale Sections, SEC5 folgt dem rechten, SEC6 dem linken Fahrgassen-Bit.

Hinweise:

- Die Pin-Zuordnung hat Vorrang vor der Default-Belegung (SEC1..6 = Section 1..6).
- Bei Danfoss-Motorkonfiguration (`motorDriverConfig` 0x01/0x03) sind SEC5/SEC6
  fuer das Ventil reserviert und werden in `updateMachineOutputs()` uebersprungen.
- Die Ausgangspolaritaet kommt wie bei Sections aus PGN 238 (`isPinActiveHigh`).

## Aenderungen 2026-12-14

1. **`handlePGN236()` wendet die neue Zuordnung sofort an.**
   Bisher wurde nur gespeichert; `updateMachineOutputs()` lief erst beim
   naechsten Zustandswechsel in PGN 239. Ein "Pin 5 = Tram Right" wirkte sonst
   erst, wenn sich irgendeine Section oder ein Tram-Bit aendert.
   Zusaetzlich: Warnung im Log, wenn PGN 236 auf einer Platine ohne
   Section-Treiber ankommt (wird gespeichert, aber nicht ausgegeben).
2. **Tram-Ausgaenge sind an "OnBoard Section Control Active" gekoppelt.**
   `updateFunctionStates()` blendet jetzt Sections (Funktionen 1-16) **und**
   Tram Right/Left (19/20) aus, wenn `isOnboardSectionControlActive()` false
   ist (Sleep-Mode in der Konfiguration oder kein PCA9685 0x44). Hyd Up/Down
   (17/18) und Geo Stop (21) bleiben wie bisher unabhaengig.
   Der Device-Settings-POST ruft nach dem Umschalten sofort
   `updateFunctionStates()` + `updateMachineOutputs()` auf - die Ausgaenge gehen
   ohne Verzoegerung bis zur naechsten PGN 239 aus.
3. **Read-only Status im Webinterface** (`GET /api/sectioncontrol/status`):
   Hardware-Status (BoardInventory 0x44), OnBoard-SC aktiv/Sleep, PGN-236-
   Zuordnung SEC1..SEC6, Live-Trambits aus PGN 239 (Roh-Bits), ob R/L auf
   einen SEC-Ausgang gemappt sind und die effektive Ausgabe (Bit UND gemappt
   UND OnBoard-SC aktiv). Karte "Section Control Status (read-only)" in den
   Device Settings (`/device`), Aktualisierung 1 Hz. Kein Schreibzugriff -
   die Zuordnung wird in AgOpenGPS gepflegt.

### Beispielantwort `/api/sectioncontrol/status`

```json
{"status":"ok","sectionOutputsAvailable":true,"sectionControlActive":true,
 "sectionControlSleepMode":false,"danfossValve":false,"tramBits":1,
 "tramRight":true,"tramLeft":false,
 "tramRightMapped":true,"tramLeftMapped":true,
 "tramRightEffective":true,"tramLeftEffective":false,
 "outputs":[{"slot":1,"function":1,"name":"Section 1"},
            {"slot":2,"function":2,"name":"Section 2"},
            {"slot":3,"function":3,"name":"Section 3"},
            {"slot":4,"function":4,"name":"Section 4"},
            {"slot":5,"function":19,"name":"Tramline Right"},
            {"slot":6,"function":20,"name":"Tramline Left"}]}
```

## Hardware-Schutz (Bestandsaufnahme)

Aus `HARDWARE_BOARD_INVENTORY.md`: `sectionOutputsAvailable` wird in
`MachineProcessor::initialize()` aus `BoardInventory` (`pca9685Section`, 0x44)
gesetzt. `updateMachineOutputs()` und `setPinHigh/Low/PWM` steigen ohne Treiber
vor jedem I2C-Zugriff aus; `isOnboardSectionControlActive()` ist Konfiguration
UND Hardware. Ein fehlender PCA9685 kostet damit weiterhin keinen Wire-Timeout.

## Pruefung / Test

### Build

```
pio run -e teensy41
```

Ergebnis 2026-12-14: SUCCESS, `FLASH code:397112, data:329628`,
`RAM1 free for local variables:12800`, `RAM2 free for malloc/new:328256`
(gegen Baseline `42a5b7a`: FLASH-Code +1328 B, RAM1/RAM2-Kopffreiraum
unveraendert).

### Manueller Test mit AgOpenGPS

1. AgOpenGPS: Konfiguration -> Module/Arduino -> Relay/Pin Config:
   `Pin 1..4` = `Section 1..4`, `Pin 5` = `Tram Right`, `Pin 6` = `Tram Left`,
   dann **Send** druecken (bzw. Fahrzeug/Werkzeug-Profil laden).
2. Log der AiO pruefen: `PGN 236 - Machine Pin Config received`,
   `Output 5 assigned to Tramline Right`, `Output 6 assigned to Tramline Left`.
3. Web: `/device` -> Karte "Section Control Status (read-only)" zeigt
   Hardware `detected`, SEC5 = `Tramline Right`, SEC6 = `Tramline Left`.
4. Im Feld Fahrgasse aktivieren: Status zeigt `Tramline Right ... ON`,
   Ausgang SEC5 schaltet (Active-High/Low wie Konfiguration).
5. `OnBoard Section Control Active` auf der Device-Settings-Seite ausschalten:
   Ausgaenge fuer Sections und Tram gehen sofort aus; Status zeigt
   `ON (output disabled)`.
6. Gegenprobe ohne bestueckten PCA9685 (bzw. BoardInventory `pca9685Section=false`):
   Status zeigt rote Hardware-Warnung; PGN 236 wird gespeichert, aber nicht
   ausgegeben.

## Offen

- Feldtest auf echter Hardware mit angeschlossenem Tram-Ventil steht noch aus.
- Wenn spaeter eine Zuordnung *ohne* AgOpenGPS gewuenscht ist (z.B. feste
  SEC5/SEC6-Belegung ab Werk), waere das ein separates EEPROM-Feld - bewusst
  nicht Teil dieses Schritts, weil PGN 236 der vorgesehene Weg ist.

