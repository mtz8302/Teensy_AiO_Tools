# Board Inventory - Bestandsaufnahme der I2C-Bausteine

Stand: 2026-11-11 · Branch `feat/board-inventory` · Basis `d6d235f`

## Das Problem

Nicht jede AiO-Platine ist voll bestueckt. Fehlt der PCA9685 auf **0x44**
(Section Control), lief `MachineProcessor::initialize()` bis jetzt in
`LOG_ERROR` + `return false` - **das ganze Modul war tot**, obwohl der Rest
der Firmware einwandfrei haette arbeiten koennen. Fehlt der PCA9685 auf
**0x70**, war nur das LED-Modul betroffen, aber es kam ebenfalls als Fehler.

Bei einer neuen Platine sucht man dann im Log nach der Ursache, statt sie
sofort zu sehen.

## Die Loesung: `BoardInventory`

`lib/aio_system/BoardInventory.{h,cpp}` probt die bekannten Adressen **einmal**
beim Start und stellt das Ergebnis als Register bereit.

```
0x20..0x27  MCP23017    I/O-Expander
0x44        PCA9685     Section Control / Danfoss-Ventil
0x48/0x49   ADS1115     externer ADC
0x4A/0x4B   BNO08x      IMU
0x70        PCA9685     LED-Treiber
```

### Warum kein voller Bus-Scan

`I2CManager::detectDevices()` existiert und scannt `0x08..0x77` - **112
Adressen**. Mit dem Teensyduino-Standard-Timeout von 50 ms pro fehlender
Adresse sind das bis zu **5,6 s**, und ein haengender Bus blockiert. Genau
deshalb stand in `initializeI2C()` seit jeher:

```cpp
// Device detection disabled - can hang with misbehaving devices
```

`BoardInventory` pingt stattdessen **nur die 14 bekannten Adressen** mit
`Wire.setTimeout(2)` - typisch **< 30 ms** - und stellt danach den
50-ms-Standard wieder her. Ein Retry mit 1 ms Pause faengt den PCA9685 ab,
der nach dem Power-On bis zu ~1 ms braucht, bevor er ACK gibt.

`detectDevices()` bleibt unveraendert und ungenutzt; es ist fuer diesen Zweck
die falsche Waffe.

## Verdrahtung

| Ort | Aenderung |
|---|---|
| `main.cpp` | `boardInventory.probe()` direkt nach `i2cManager.initializeI2C()`, **vor** allen I2C-Modulen |
| `MachineProcessor::checkPCA9685()` | nutzt den Bestand statt eigenem Ping (Fallback, falls `probe()` nicht lief) |
| `MachineProcessor::initialize()` | bei fehlendem Chip **kein** `return false` mehr - die PGN-Handler bleiben registriert, damit AgOpenGPS und die Web-UI keine Timeouts sehen |
| `MachineProcessor::updateMachineOutputs()`, `setPinHigh/Low/PWM` | steigen aus, bevor ein I2C-Zugriff passiert |
| `MachineProcessor::isOnboardSectionControlActive()` | **Config UND Hardware** - ohne Treiber gibt es keine Onboard-SC, auch wenn die Konfiguration sie einschaltet |
| `LEDManagerFSM::init()` | nutzt den Bestand statt eigenem Ping |
| `SimpleWebManager` | `GET /api/hardware/inventory` |

### Der eine Ausstiegspunkt

`MachineProcessor` hat **22** Stellen, die `getSectionOutputs()` aufrufen. Ein
Umbau aller waere invasiv. Weil alle Ausgaben ueber `updateMachineOutputs()`
und die drei `setPin*`-Helfer laufen, reichen **vier** Guards. Wichtig dabei:
ein I2C-Schreibzugriff auf einen **nicht bestueckten** Chip kostet jedes Mal
den Wire-Timeout - im 100-Hz-Takt waere das ein Bremsklotz, nicht nur ein
Schoenheitsfehler.

`updateSectionOutputs()` ist toter Code (wird nirgends aufgerufen) und bleibt
unangetastet.

## Was NICHT erkennbar ist

**Der PWM-Motortreiber** (DRV8701 / Cytron MD30C / IBT-2). Er haengt an
PWM-Pins und einem nFAULT-Pin und hat **keinen I2C-Anschluss**. Er kommt
weiterhin aus der Konfiguration (PGN251 Byte 8) bzw. aus dem
Keya-CAN-Heartbeat (`MotorDriverManager`).

- **Keya** → CAN, nicht I2C. Der Auto-Detect im Code ist auskommentiert
  (`performDetection`: "No more Keya auto-detection").
- **Danfoss** → laeuft ueber PCA9685 0x44, ist also vom `pca9685Section`-Flag
  mit abgedeckt - **aber 0x44 kann SC und Danfoss nicht unterscheiden.** Das
  entscheidet die Konfiguration, nicht die Probe.

Wer den Motortreiber wirklich erkennen will, braucht einen
**Hardware-Indikator** auf der Platine (ID-Pin oder ID-Widerstand am ADC).
Das ist eine Platinen-Design-Entscheidung, keine Firmware-Frage.

## Fallstrick 0x4A/0x4B

Diese Adresse ist **doppeldeutig**: BNO08x sitzt dort, ein ADS1115 mit
ADDR->SDA/SCL aber auch. `I2CManager::identifyDevice()` nimmt BNO08x an. Bei
den AiO-Platinen ist 0x4A der BNO. Eine Platine ohne IMU, aber mit ADS1115
auf 0x4A, wuerde ein falsches "BNO08x vorhanden" melden. Ohne chipspezifische
Register zu lesen sind die beiden nicht unterscheidbar - bewusst in Kauf
genommen und im Header dokumentiert.

## Messwerte

```
Build teensy41: SUCCESS, FLASH 395784 B (+320 B gegen d6d235f)
Probe-Dauer:    typisch < 30 ms (14 Adressen, 2 ms Timeout, 1 Retry)
```

## Offen

- **Runtime-Re-Probe** (Hot-Plug) ist bewusst nicht drin: I2C-Verkehr im
  100-Hz-Regelkreis ist ein Risiko. Wenn gebraucht, dann als eigener Task mit
  niedriger Prioritaet.
- **Override-Maske** in der Config: falls die Probe einen vorhandenen Chip
  nicht sieht (z.B. kalte Loetstelle), waere ein "erzwinge vorhanden" nuetzlich.
  Heute nicht implementiert - die Module fallen dann auf ihren eigenen Ping
  zurueck, weil `probe()`-Ergebnis und `isProbed()` getrennt sind.
- **Anzeige in der Web-UI**: der Endpoint liefert JSON, eine eigene Seite gibt
  es noch nicht.
