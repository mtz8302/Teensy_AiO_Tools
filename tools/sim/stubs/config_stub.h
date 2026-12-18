#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: NUR die Instanz/der Include fuer ConfigManager.
//
// GEFAHR (10-11, siehe Register B7.31): hier stand eine ZWEITE Definition von
// class ConfigManager (byte-identisch zu ConfigManager.h - heute harmlos, aber
// eine einzige spaetere Feld-Aenderung in nur einer Fassung erzeugt zwei
// verschiedene LAYOUTS in einem Programm = ODR-Verletzung, und dann liest eine
// Uebersetzungseinheit stillschweigend falsche Felder (so geschehen bei
// GNSSData: 120 vs 128 Byte, Wert 72 = 'H' bei headingQuality).
// RICHTIG ist EINE Definition: ConfigManager.h.
// ---------------------------------------------------------------------------
#include "ConfigManager.h"


