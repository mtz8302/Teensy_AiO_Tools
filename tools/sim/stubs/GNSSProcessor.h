#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: GNSSProcessor + GNSSData (globaler gnssProcessor).
// Der Datensatz ist genau das, was der ECHTE HeadingBridge.cpp liest
// (Inventar 2026-10-11: 26 Felder). Der Harness fuellt ihn aus dem Log
// (~22 Felder direkt; latDir/lonDir, hasPosition, hasDualHeading, hasINS und
// speedKnots werden abgeleitet).
// Typen teilweise aus der Nutzung abgeleitet -> der erste Compile korrigiert sie.
// ---------------------------------------------------------------------------
#include <cstdint>
#include "arduino_compat.h"

class GNSSProcessor {
public:
    struct GNSSData {
        // --- Position ---
        bool     isValid         = false;
        bool     hasPosition     = false;
        double   latitude        = 0.0;      // Grad, dezimal
        double   longitude       = 0.0;
        double   latitudeNMEA    = 0.0;      // wie in $GGA empfangen
        double   longitudeNMEA   = 0.0;
        char     latDir          = 'N';
        char     lonDir          = 'E';
        float    posStdDevLat    = 0.0f;     // Meter
        float    posStdDevLon    = 0.0f;
        // --- Loesungsqualitaet ---
        uint8_t  fixQuality      = 0;
        uint8_t  numSatellites   = 0;
        float    hdop            = 0.0f;
        bool     hasVelocity     = false;
        float    speedKnots      = 0.0f;
        // --- Heading / Lage ---
        bool     hasDualHeading  = false;
        bool     hasINS          = false;
        // INS-Lage (Grad) - der VWAS nutzt insRoll fuer die roll-gebinnete Nullpunkt-
        // Beobachtung; im Sim aus dualRoll bzw. 0 (kein INS im Log) gespeist.
        float    insPitch        = 0.0f;
        float    insRoll         = 0.0f;
        float    headingTrue     = 0.0f;
        float    dualHeading     = 0.0f;     // Grad, BODY-Rahmen
        float    dualRoll        = 0.0f;
        uint8_t  headingQuality  = 0;        // qf: 0 none / 4 RTK-fixed / 5 float
        // --- Unicore (UNIHEADINGA) ---
        float    uniHeadingDeg      = 0.0f;
        float    uniHdgStdDevDeg    = 0.0f;  // 1-sigma Heading (Grad)
        float    uniPitchDeg        = 0.0f;
        float    uniPtchStdDevDeg   = 0.0f;
        float    uniLengthM         = 0.0f;  // geloeste Basislaenge
        bool     uniSolValid        = false;
        float    baselineLengthM    = 0.0f;  // 0 = unbekannt (F9P)
        // --- INS (andere Konsumenten) ---
        uint8_t  insAlignmentStatus = 0;
    };

    const GNSSData& getData() const { return m_data; }
    GNSSData&       mutableData()   { return m_data; }   // fuer den Harness
    bool  isValid()  const { return m_data.isValid; }
    bool  hasGPS()   const { return m_data.hasPosition; }
    bool  hasFix()   const { return m_data.isValid && (m_data.fixQuality > 0); }

    // --- Zeitstempel-Schnittstellen, die der ECHTE 100-Hz-Tick abfragt -------
    // (HeadingBridge::update: getHprCount(), getHprAgeMs(), getVtgAgeMs())
    // Der Harness setzt sie aus den Log-Zeitstempeln: eine neue Attitude-Sentence
    // erhoeht hprCount und setzt hprAgeMs = 0; sie altert dann mit der Tick-Zeit.
    uint32_t getHprCount() const { return m_hprCount; }
    uint32_t getHprAgeMs() const { return m_hprAgeMs; }
    uint32_t getVtgAgeMs() const { return m_vtgAgeMs; }
    void setHprArrived() { m_hprCount++; m_hprAgeMs = 0; }
    void setVtgArrived() { m_vtgAgeMs = 0; }
    void ageBy(uint32_t ms) { m_hprAgeMs += ms; m_vtgAgeMs += ms; }

    // --- weitere Abfragen des ECHTEN Codes (Compile-Meldungen 10-11) ----------
    // UniHEADINGA-Saetze zaehlen wie HPR (im Log ueber die Attitude-Frames sichtbar);
    // Position-Zaehler/Alter kommen aus den Log-Zeitstempeln.
    uint32_t getUniCount()      const { return m_uniCount; }
    uint32_t getPositionAgeMs() const { return m_posAgeMs; }
    uint32_t getPositionCount() const { return m_posCount; }
    void setUniArrived()      { m_uniCount++; }
    void setPositionArrived() { m_posCount++; m_posAgeMs = 0; }
    void agePositionBy(uint32_t ms) { m_posAgeMs += ms; }

private:
    GNSSData m_data;
    uint32_t m_hprCount = 0;
    uint32_t m_hprAgeMs = 0xFFFFFFFFu;
    uint32_t m_vtgAgeMs = 0xFFFFFFFFu;
    uint32_t m_uniCount = 0;
    uint32_t m_posCount = 0;
    uint32_t m_posAgeMs = 0xFFFFFFFFu;
};

extern GNSSProcessor gnssProcessor;
