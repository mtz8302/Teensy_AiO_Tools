#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: NUR der Include fuer IMUProcessor/IMUData.
//
// GEFAHR (10-11, siehe Register B7.31): hier stand eine ZWEITE Definition von
// IMUProcessor/IMUData (byte-identisch zu IMUProcessor.h - heute harmlos, aber
// eine spaetere Feld-Aenderung in nur einer Fassung erzeugt zwei verschiedene
// LAYOUTS in einem Programm = ODR-Verletzung; genau so entstand der GNSSData-
// Fehler mit 120 vs 128 Byte). RICHTIG ist EINE Definition: IMUProcessor.h.
// ---------------------------------------------------------------------------
#include "IMUProcessor.h"
