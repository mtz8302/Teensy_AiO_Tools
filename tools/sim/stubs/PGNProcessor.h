#pragma once
// Simulator-Stub PGNProcessor (Netzwerk-Pfad wird im Sim nicht gebraucht)
#include "Arduino.h"
class PGNProcessor {
public:
    void init() {}
    void process() {}
    bool isRegistered(int) const { return false; }
};
inline PGNProcessor pgnProcessor;
