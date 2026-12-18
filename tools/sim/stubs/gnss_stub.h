#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: NUR der globale Empfaenger (die Klasse lebt in GNSSProcessor.h).
//
// GEFAHR, die hier gelauert hat (10-11, gefunden per Bisect, siehe Register B7.31):
// In DIESER Datei stand frueher eine ZWEITE Definition von GNSSProcessor/GNSSData -
// und tools/sim/stubs/GNSSProcessor.h hat ebenfalls eine. Zwei Definitionen derselben
// Klasse in einem Programm = ODR-Verletzung: die Uebersetzungseinheiten bekamen
// UNTERSCHIEDLICHE LAYOUTS (120 vs 128 Byte, weil insPitch/insRoll nur in einer
// Fassung standen). Die Bridge las dadurch `headingQuality` 8 Byte daneben (Wert 72
// = ASCII 'H') und verwarf jeden Lageframe mit "qf" -> die Bridge wirkte im Sim
// kaputt, obwohl KEIN Laufzeitpfad schuld war (weder VWAS-init noch -update noch
// die Harness-Zubringer). Deshalb: EINE Definition, hier nur der Include.
// ---------------------------------------------------------------------------
#include "GNSSProcessor.h"

