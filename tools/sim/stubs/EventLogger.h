#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: ersetzt lib/aio_system/EventLogger.h im [env:sim]-Build.
// Gleicher Dateiname -> tools/sim/stubs MUSS im Include-Pfad VOR lib/aio_system stehen.
// Zweck: die LOG_*-Aufrufe des ECHTEN HeadingBridge.cpp werden zu No-Ops.
// Die Enum-Namen sind aus den Log-Zeilen abgeleitet (INFO/GNSS, INFO/STEER,
// DEBUG/MACH, INFO/CFG, INFO/NET, INFO/CAN, INFO/AUTOSTEER). Sollte der Compiler
// einen anderen Namen verlangen, meldet er es -> hier ergaenzen.
// ---------------------------------------------------------------------------
#include <cstdint>

enum class EventSeverity : uint8_t {
    DEBUG = 0, INFO, NOTICE, WARNING, ERROR, CRITICAL, ALERT
};

enum class EventSource : uint8_t {
    SYSTEM = 0, NETWORK = 1, CONFIG = 2, MACHINE = 3, GNSS = 4,
    AUTOSTEER = 5, STEER = 6, CAN = 7, IMU = 8, NAV = 9, WEB = 10, LOG = 11
};

class EventLogger {
public:
    static EventLogger* getInstance() {
        static EventLogger inst;
        return &inst;
    }
    void log(EventSeverity, EventSource, const char*, ...) {}
    void logf(EventSeverity, EventSource, const char*, ...) {}
};

// LOG_*-Ausgabe: standardmaessig still (wie bisher). Mit SIM_LOG=1 gehen die Firmware-
// Logzeilen auf stdout - ohne das war im Sim KEINE Firmware-Warnung sichtbar (z. B. die
// Referenzpruefung in HeadingBridge). Bewusst roh: Tag + Format + Umbruch, kein Level-Filter.
#include <cstdio>
#include <cstdlib>
static inline bool simLogEnabled() {
    static const bool on = (std::getenv("SIM_LOG") != nullptr);
    return on;
}
#define SIM_LOG_EMIT(tag, ...) \
    do { if (simLogEnabled()) { std::printf(tag __VA_ARGS__); std::printf("\n"); } } while (0)
#define LOG_ALERT(source, ...)    do { (void)(source); SIM_LOG_EMIT("[ALERT] ", __VA_ARGS__); } while (0)
#define LOG_CRITICAL(source, ...) do { (void)(source); SIM_LOG_EMIT("[CRIT] ", __VA_ARGS__); } while (0)
#define LOG_ERROR(source, ...)    do { (void)(source); SIM_LOG_EMIT("[ERR] ", __VA_ARGS__); } while (0)
#define LOG_WARNING(source, ...)  do { (void)(source); SIM_LOG_EMIT("[WARN] ", __VA_ARGS__); } while (0)
#define LOG_NOTICE(source, ...)   do { (void)(source); SIM_LOG_EMIT("[NOTE] ", __VA_ARGS__); } while (0)
#define LOG_INFO(source, ...)     do { (void)(source); SIM_LOG_EMIT("[INFO] ", __VA_ARGS__); } while (0)
#define LOG_DEBUG(source, ...)    do { (void)(source); SIM_LOG_EMIT("[DBG] ", __VA_ARGS__); } while (0)
