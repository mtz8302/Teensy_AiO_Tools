# Teensy_AiO_Tools

Tools, a host simulator and the measurement notes that belong to the AiO v26
Teensy firmware (AgOpenGPS). They live in a separate repository on purpose: the
firmware repository does not need them, and they are not part of the upstream
pull request.

Nothing in here changes the firmware. The tools read the field logs, replay a
recorded drive through the real firmware sources on the PC, or answer a
measurement question about a log.

## Contents

| Folder | What it is |
|---|---|
| `tools/sim/` | Host build of the real heading-bridge sources (`HeadingBridge`, `PositionHistory`, `PositionHistoryService`, `WheelAngleFusion`) against stubs. Replays a recorded drive and can show the result live in AgOpenGPS/AgIO. Start: `tools/sim/README.md` |
| `tools/analysis/` | PowerShell tools for the 10 Hz `HR` log lines of a recorded drive. The catalogue "question -> tool" is `tools/analysis/README.md` |
| `tools/heading_bridge/` | The older `HBUF` analysis scripts used for `knowledge/heading_bridge_concept.md` (English README) |
| `knowledge/` | Measurement notes and design documents (mostly German): heading bridge, virtual WAS, roll, position ring, section control, board inventory, replay simulator |

## How the simulator is built

See `tools/sim/README.md`. It compiles the copies in `tools/sim/src` - these
are copies of the firmware sources. When the firmware changes on the
heading/VWAS path, copy the file over and rebuild; the simulator deliberately
does not include the firmware tree.

The PlatformIO environment for the simulator (`[env:sim]`) is build glue and
lives with the private firmware line, not in the upstream pull request.

## Logs

Recorded field logs (raw `HR`/`PH` lines) are **not** in this repository - they
contain positions and are kept locally.

## License

Same as the firmware: GPL-3.0 (see `LICENSE.md`).
