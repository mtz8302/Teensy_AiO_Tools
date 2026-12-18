#pragma once
// ---------------------------------------------------------------------------
// tools/sim/stubs/motor_stub.h - Encoder/Motor-Ersatz fuer den VWAS im Sim.
//
// Der VWAS liest vom Motor NUR die Position (getPosition/getPositionDelta).
// Der Harness setzt sie je Fix aus dem Log - inverse Umrechnung
// (counts = winkel * cpd), so dass die Roh->Grad-Umrechnung des VWAS genau den
// geloggten Winkel ergibt. Damit replayt die Kette
//     Encoder -> VWAS (Nullpunkt/Roll-Bins/Trim) -> wheel angle -> Bridge
// vollstaendig.
//
// Ab dem Log-Stand 10-11 traegt das Log den ROHEN Zaehler (`enc_cnt`): dann kann
// der Harness direkt den Rohwert einspielen (setCounts) und man sieht zusaetzlich
// die Encoder-Quantisierung.
// ---------------------------------------------------------------------------
#include "MotorDriverInterface.h"

class MotorStub : public MotorDriverInterface {
public:
    bool init() override { return true; }
    void enable(bool en) override { status.enabled = en; }
    void setPWM(int16_t pwm) override { status.targetPWM = pwm; status.actualPWM = pwm; }
    void stop() override { status.targetPWM = 0; status.actualPWM = 0; }
    MotorStatus getStatus() const override { return status; }
    MotorDriverType getType() const override { return MotorDriverType::KEYA_SERIAL; }
    const char* getTypeName() const override { return "SIM_STUB"; }
    bool hasCurrentSensing() const override { return false; }
    bool hasPositionFeedback() const override { return true; }
    // Diese drei sind ebenfalls rein virtual im Interface (10-11 ergaenzt):
    bool  isDetected() override { return true; }
    void  handleKickout(KickoutType, float) override {}
    float getCurrentDraw() override { return 0.0f; }
    float getPosition() const override { return (float)counts; }
    int32_t getPositionDelta() override { const int32_t dlt = counts - lastCounts; lastCounts = counts; return dlt; }

    // --- Harness -----------------------------------------------------------
    void setCounts(int32_t c) { counts = c; }
    void setCountsFromDeg(float deg, float cpd) {
        if (cpd == 0.0f) { return; }
        setCounts((int32_t)((deg * cpd) + (deg >= 0.0f ? 0.5f : -0.5f)));
    }
private:
    int32_t     counts = 0;
    int32_t     lastCounts = 0;
    MotorStatus status{};
};

// Global wie gnssProcessor/headingBridge - der Harness und hr_writer.h greifen zu.
inline MotorStub g_motorStub;
