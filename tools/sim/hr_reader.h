#pragma once
// ---------------------------------------------------------------------------
// tools/sim/hr_reader.h - liest HR-Zeilen (das Log der Firmware) in eine
// Record-Liste. Nur die Spalten, die die Bridge als EINGANG braucht.
//
// Spalten (0-basiert, nach "HR,", verifiziert an der HR_HDR-Zeile der Logs):
//   0 t_ms | 1 lat | 2 lon | 3 v_m/s | 4 cog | 5 att(dualHeading, BODY) | 6 roll
//   7 qf(headingQuality) | 8 sats | 9 fixQ | 10 wheel | 24 baseline_m |
//   40 pos_sigma_m | 57 hdop | 86 uni_len | 87 uni_hdg | 88 uni_pitch |
//   89 uni_hdgsd | 90 uni_ptchsd | 98/99 pub_lat/lon
//
// Bezugssysteme/Ableitungen (siehe knowledge/heading_findings_2026-10-10.md):
//   * speedKnots  = v_mps * 1.943844
//   * headingTrue = cog (Spalte 4)  -> geographischer Kurs fuer den COG-Crosscheck
//   * dualHeading = att (Spalte 5)  -> Basislinie, QUER montiert (-88,2 Grad)
//   * uniSolValid = (fixQ > 0)
// ---------------------------------------------------------------------------
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

struct HrRecord {
    uint32_t tMs = 0;
    double   lat = 0.0, lon = 0.0;
    double   pubLat = 0.0, pubLon = 0.0;
    float    vMps = 0.0f;
    float    cogDeg = 0.0f;
    float    dualHeading = 0.0f;
    float    dualRoll = 0.0f;
    float    wheelDeg = 0.0f;
    float    baselineM = 0.0f;
    float    posSigmaM = 0.0f;
    float    hdop = 0.0f;
    float    uniLenM = 0.0f;
    float    uniHdgDeg = 0.0f;
    float    uniPitchDeg = 0.0f;
    float    uniHdgSdDeg = 0.0f;
    float    uniPtchSdDeg = 0.0f;
    uint8_t  qf = 0, sats = 0, fixQ = 0;
    // --- ab hier mitgefuehrt (10-11): der VWAS/Trim-Kontext des Feldes ----------
    // wq      = die Lenkwinkel-Qualitaet, die die FIRMA in der Fahrt hatte (Spalte 56).
    //           Damit verhaelt sich die Bridge im Sim wie im Feld (AutosteerProcessor
    //           speist genau diesen Wert ein), unabhaengig vom Sim-VWAS.
    // guid    = Guidance-Bit (Spalte 51) -> steuert die Trim-Sperre im VWAS.
    // encOff  = der ANGEWANDTE VWAS-Nullpunkt (Spalte 103, erst ab 10-11 im Log).
    //           Ein Log, das MITTEN in der Fahrt beginnt, hatte schon einen gelernten
    //           Nullpunkt -> den muss der Sim beim Start uebernehmen (setEncoderOffsetDirect).
    // encCnt  = roher Encoderzaehler (Spalte 101) - ab 10-11 im Log.
    int32_t  encCnt = 0;
    float    encOff = 0.0f;
    int      wq = -1;
    uint8_t  guid = 0;
    // Setzt voraus, dass das Log die neuen Spalten hat (ab 10-11) - sonst false.
    bool     hasVwasCols = false;
};

// Einfaches, robustes Lesen: die HR-Zeilen stehen zwischen den Log-Zeilen,
// jeweils beginnend mit "HR," (ggf. nach einem '>'). Es wird nur auf die
// Spaltenanzahl geprueft, damit Format-Erweiterungen nicht brechen.
inline bool readHrLog(const std::string& path, std::vector<HrRecord>& out) {
    FILE* f = std::fopen(path.c_str(), "rb");
    if (!f) { return false; }
    std::string buf;
    buf.reserve(1 << 22);
    char chunk[65536];
    size_t n;
    while ((n = std::fread(chunk, 1, sizeof(chunk), f)) > 0) { buf.append(chunk, n); }
    std::fclose(f);

    // WICHTIG (gemessen 10-11): das Log ist EINE EINZIGE Zeile
    // (1.186.406 Bytes, 1402 x "HR,", 0 x '\n')! Delimiter sind '>' davor und
    // '<' danach - genau wie in den PowerShell-Werkzeugen
    // (Regex "(?:^|>)HR,(?<r>[^<]*)"). NICHT auf Zeilenumbrueche verlassen,
    // sonst wird nur EIN Satz gelesen. Die Kopfzeile ">HR_HDR," faellt automatisch
    // heraus, weil sie nicht mit ">HR," beginnt.
    size_t pos = 0;
    while (true) {
        const size_t k = buf.find(">HR,", pos);
        if (k == std::string::npos) { break; }
        const size_t e = buf.find('<', k);
        if (e == std::string::npos) { break; }
        const std::string line = buf.substr(k + 4, e - k - 4);
        pos = e;
        // Felder zaehlen und splitten
        std::vector<std::string> c;
        size_t s = 0;
        while (true) {
            size_t d = line.find(',', s);
            if (d == std::string::npos) { c.push_back(line.substr(s)); break; }
            c.push_back(line.substr(s, d - s));
            s = d + 1;
        }
        if (c.size() < 100) { continue; }
        HrRecord r;
        r.tMs = (uint32_t)std::strtoul(c[0].c_str(), nullptr, 10);
        r.lat = std::atof(c[1].c_str());
        r.lon = std::atof(c[2].c_str());
        r.vMps = (float)std::atof(c[3].c_str());
        r.cogDeg = (float)std::atof(c[4].c_str());
        r.dualHeading = (float)std::atof(c[5].c_str());
        r.dualRoll = (float)std::atof(c[6].c_str());
        r.qf = (uint8_t)std::atoi(c[7].c_str());
        r.sats = (uint8_t)std::atoi(c[8].c_str());
        r.fixQ = (uint8_t)std::atoi(c[9].c_str());
        r.wheelDeg = (float)std::atof(c[10].c_str());
        r.baselineM = (float)std::atof(c[24].c_str());
        r.posSigmaM = (float)std::atof(c[40].c_str());
        r.hdop = (float)std::atof(c[57].c_str());
        r.uniLenM = (float)std::atof(c[86].c_str());
        r.uniHdgDeg = (float)std::atof(c[87].c_str());
        r.uniPitchDeg = (float)std::atof(c[88].c_str());
        r.uniHdgSdDeg = (float)std::atof(c[89].c_str());
        r.uniPtchSdDeg = (float)std::atof(c[90].c_str());
        r.pubLat = std::atof(c[98].c_str());
        r.pubLon = std::atof(c[99].c_str());
        // --- VWAS/Trim-Kontext (10-11) -------------------------------------
        // Alle Zugriffe mit Schranke: aeltere Logs haben diese Spalten nicht.
        if (c.size() > 57) { r.wq   = std::atoi(c[56].c_str()); }
        if (c.size() > 51) { r.guid = (uint8_t)std::atoi(c[51].c_str()); }
        if (c.size() > 103) {
            r.encCnt = (int32_t)std::strtol(c[101].c_str(), nullptr, 10);
            r.encOff = (float)std::atof(c[103].c_str());
            r.hasVwasCols = true;
        }
        out.push_back(r);
    }
    return !out.empty();
}
