#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: ConfigManager.
// Bestaetigt aus HeadingBridge.cpp: isBridgeSteerScaleValid(), getBridgeSteerScale().
// Alle weiteren getX()-Aufrufe, die der Compiler meldet, werden hier als
// generische Rueckgaben ergaenzt (Default 0/false) -> Defaults = "nichts gelernt".
// Spaeter: Werte aus -Config k=v Argumenten.
// ---------------------------------------------------------------------------
#include <cstdint>
#include <cstring>

class ConfigManager {
public:
    // --- Steer-Scale (Bridge) ---
    bool  isBridgeSteerScaleValid() const { return false; }
    float getBridgeSteerScale()     const { return 1.0f; }

    // --- bekannte Abfragen anderer Module (fuer den Build vorhanden) ---
    bool    getINSUseFusion()       const { return false; }
    uint16_t getSteerSensorCounts() const { return 0; }
    int16_t getWasOffset()          const { return 0; }
    bool    getGPSPassThrough()     const { return false; }

    // --- generische Defaults (werden bei Bedarf ergaenzt) ---
    float   getBridgeSteerScaleMin()   const { return 0.5f; }
    float   getBridgeSteerScaleLimit() const { return 2.0f; }

    // --- Setter, die der ECHTE Code aufruft (updateSteerScaleCalibration) ---
    void setBridgeSteerScale(float /*scale*/, bool /*valid*/) {}
    void saveHeadingBridgeConfig() {}

    // --- physische Basislänge (Antennenabstand), vom Betreiber eingegeben ----
    // (Compile-Meldungen 10-11: isBridgePhysicalBaselineValid / getBridgePhysicalBaselineM
    //  / setBridgePhysicalBaselineM). Im Sim: "nicht gesetzt" -> die Bridge lernt sie.
    bool  isBridgePhysicalBaselineValid() const { return false; }
    float getBridgePhysicalBaselineM()    const { return 0.0f; }
    void  setBridgePhysicalBaselineM(float /*m*/, bool /*valid*/) {}

    // --- dualHeadingOffset aus dem EEPROM (HeadingBridge.cpp:123/124/420) ----
    // Im Sim: "nicht gespeichert" -> die Bridge bildet den Versatz selbst.
    bool  isBridgeDualHeadingOffsetValid() const { return false; }
    float getBridgeDualHeadingOffsetDeg()  const { return 0.0f; }
    void  setBridgeDualHeadingOffsetDeg(float /*deg*/, bool /*valid*/) {}

    // B10.51: Antennen-Vorlauf im Sim setzbar (SIM_ANT_PIVOT), Default: aus.
    bool  isBridgeAntennaPivotValid() const { return s_pivValid; }
    float getBridgeAntennaPivotM()    const { return s_pivM; }
    void  setBridgeAntennaPivotM(float m, bool valid) { s_pivM = m; s_pivValid = valid; }
    bool  s_pivValid = false;
    float s_pivM = 0.0f;
};

inline ConfigManager configManager;   // C++17: keine .cpp-Datei noetig
