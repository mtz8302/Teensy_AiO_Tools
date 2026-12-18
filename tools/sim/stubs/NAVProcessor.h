#pragma once
// Simulator-Stub NAVProcessor (nur damit die Includes aufhoeren zu ziehen)
#include "Arduino.h"
enum class NavMessageType { NONE, PANDA, PAOGI };
class NAVProcessor {
public:
    void sendImmediately() {}
    void setFixQualityOverride(int) {}
    int  paogiFixQualityOverride = -1;
};
inline NAVProcessor navProcessor;
