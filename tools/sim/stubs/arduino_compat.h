#pragma once
// ---------------------------------------------------------------------------
// Simulator-Stub: Arduino/Teensy-Ersatz fuer den [env:sim]-Build.
// Wird VOR den echten Headern eingebunden (main.cpp zuerst, danach die echten
// Quelldateien von HeadingBridge/PositionHistory).
// Enthaelt NUR, was die echten Quelldateien nachweislich benoetigen
// (Inventar 2026-10-11: FLASHMEM 37x, Serial 4x, millis() 15x, micros()/PROGMEM 0x).
// ---------------------------------------------------------------------------
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cmath>
#include <math.h>          // C-Makros: isfinite() (Arduino liefert sie im globalen Namensraum)
#include <cstring>
#include <cstdarg>
#include <algorithm>
#include <string>

// --- Arduino-Makros, die der echte Build mitbringt ---------------------------
// (measured 10-11 beim VWAS-Einbau: WheelAngleFusion nutzt min/max/isfinite)
// WICHTIG: NICHT als Makros! Arduino definiert min/max als Makros, aber die
// C++-Standardbibliothek (bits/chrono.h, algorithm) benutzt std::min/std::max -
// mit Makros bricht sie sofort ("expected unqualified-id before '('").
// Deshalb globale Funktions-Templates (wie Arduino sie wirken laesst) und
// isfinite aus <math.h> (oben inkludiert, C99-Makro).
template <typename T> inline T min(T a, T b) { return (a < b) ? a : b; }
template <typename T> inline T max(T a, T b) { return (a > b) ? a : b; }
// isfinite kommt aus <math.h> (oben inkludiert) - NICHT selbst definieren,
// das kollidiert mit der C++-Deklaration (gemessen 10-11).

// --- Teensy-Attribute ohne Wirkung -----------------------------------------
#define FLASHMEM
#define DMAMEM
#define PROGMEM
#define FASTRUN
#define IRAM_ATTR

// --- Arduino-Flash-Helfer (HeadingBridge.cpp:264 nutzt F("...")) -------------
#ifndef F
#define F(x) (x)
#endif
#ifndef PSTR
#define PSTR(x) (x)
#endif
#ifndef pgm_read_byte
#define pgm_read_byte(p) (*(const unsigned char*)(p))
#endif

// --- Konstanten -------------------------------------------------------------
#ifndef PI
#define PI 3.14159265358979323846f
#endif
#ifndef DEG_TO_RAD
#define DEG_TO_RAD 0.017453292519943295f
#endif
#ifndef RAD_TO_DEG
#define RAD_TO_DEG 57.29577951308232f
#endif

// --- Scheinbare Zeit: wird vom Harness pro Tick gesetzt ---------------------
extern uint32_t g_simNowMs;
inline uint32_t millis() { return g_simNowMs; }
inline uint32_t micros() { return (uint32_t)(g_simNowMs * 1000u); }
inline void delay(uint32_t) {}
inline void delayMicroseconds(uint32_t) {}
inline void yield() {}

// --- constrain (Teensy-Arduino) --------------------------------------------
template <typename T> inline T constrain(T x, T a, T b) { return (x < a) ? a : ((x > b) ? b : x); }

// --- Serial ohne Ausgabe ----------------------------------------------------
class SimSerial {
public:
    void begin(unsigned long) {}
    void end() {}
    int  available() { return 0; }
    int  availableForWrite() { return 1024; }   // HeadingBridge.cpp:3922 fragt danach
    int  read() { return -1; }
    void flush() {}
    size_t write(uint8_t) { return 1; }
    size_t write(const uint8_t*, size_t n) { return n; }
    size_t print(const char*) { return 0; }
    size_t print(int) { return 0; }
    size_t print(unsigned int) { return 0; }
    size_t print(long) { return 0; }
    size_t print(unsigned long) { return 0; }
    size_t print(double, int = 2) { return 0; }
    size_t print(float, int = 2) { return 0; }
    size_t println() { return 0; }
    size_t println(const char*) { return 0; }
    size_t println(int) { return 0; }
    size_t println(long) { return 0; }
    size_t println(unsigned long) { return 0; }
    size_t println(double, int = 2) { return 0; }
    size_t printf(const char*, ...) { return 0; }
    void   setDebugOutput(bool) {}
};
extern SimSerial Serial;
