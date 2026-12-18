#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: IMUProcessor + IMUData.
// S1: IMU INAKTIV (keine verbaut, im Log `imu_flags = 0`).
// Feldnamen aus dem ECHTEN Code (HeadingBridge.cpp, 100-Hz-update):
//   imu.isValid, imu.quality, imu.timestamp, imu.heading, imu.yawRate
//   imuProcessor.isActive(), getCurrentData(), getIMUType() != IMUType::TM171
// ---------------------------------------------------------------------------
#include <cstdint>

enum class IMUType : uint8_t { NONE = 0, TM171 = 1, BNO = 2, UNKNOWN = 255 };

struct IMUData {
    bool     isValid    = false;
    uint8_t  quality    = 0;
    uint32_t timestamp  = 0;
    float    heading    = 0.0f;      // Grad, offsetfrei
    float    roll       = 0.0f;
    float    pitch      = 0.0f;
    float    yawRate    = 0.0f;      // Grad/s
    float    accelX     = 0.0f;
    float    accelY     = 0.0f;
    float    accelZ     = 0.0f;
};

class IMUProcessor {
public:
    bool isActive() const { return false; }        // S1: keine IMU
    bool isValid()  const { return false; }
    IMUType getIMUType() const { return IMUType::NONE; }
    const IMUData& getCurrentData() const { return m_data; }
    IMUData& mutableData() { return m_data; }      // fuer den Harness (S3)
    // 10-13: PositionHistoryService braucht das Alter des letzten IMU-Pakets. S1 hat keine
    // IMU => "uralt" (0xFFFFFFFF), damit im Ring s.imuAgeMs saturiert und F_IMU_* NICHT
    // gesetzt werden (genau die Semantik der echten Klasse: isActive() = Alter < 100 ms).
    uint32_t getTimeSinceLastPacket() const { return 0xFFFFFFFFu; }
private:
    IMUData m_data;
};

inline IMUProcessor imuProcessor;   // C++17: keine .cpp-Datei noetig
