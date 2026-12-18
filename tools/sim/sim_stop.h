#pragma once
// ---------------------------------------------------------------------------
// tools/sim/sim_stop.h - den Echtzeit-Replay sauber anhalten.
//
// Wege zum Stoppen (alle mit Abschlussbericht "STOPP: <Grund> (nach X s Logzeit)"):
//   1. ESC / q / Q         in der Konsole (wenn ein Fenster angehaengt ist)
//   2. Strg+C / Fenster-X  SetConsoleCtrlHandler -> sauberes Ende statt Abbruch
//   3. Stop-Datei          "sim_stop.flag" im Arbeitsverzeichnis ANLEGEN
//                          (funktioniert auch bei versteckt gestartetem Prozess)
//   4. AgIO-Watchdog       laeuft AgIO.exe nicht mehr -> nach Karenz Stop.
//                          Nur aktiv, wenn AgIO beim Start lief (dann gibt es einen
//                          Abnehmer fuer PAOGI) und nur im Echtzeitlauf.
//   5. Dialogbox           Argument "dialog"/"box" bzw. SIM_DIALOG=1:
//                          "OK = weiterlaufen  /  Abbrechen = sofort stoppen"
//
// Kein std::thread: MinGW braucht dafuer -pthread. Die Dialogbox laeuft in einem
// eigenen Win32-Thread (CreateThread), damit die 100-Hz-Schleife weiterlaeuft,
// solange die Box offen ist - "Abbrechen" bleibt also jederzeit klickbar.
// ---------------------------------------------------------------------------
#include <winsock2.h>          // MUSS vor <windows.h> stehen
#include <windows.h>
#include <tlhelp32.h>
#include <conio.h>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>

// Wanduhr in Sekunden (monoton) - gemeinsame Zeitbasis von main.cpp und hier.
inline double wallNowS() {
    return std::chrono::duration<double>(
               std::chrono::steady_clock::now().time_since_epoch()).count();
}

// Laeuft ein Prozess mit diesem Namen? (ANSI, Gross-/Kleinschreibung egal)
inline bool simProcessAlive(const char* exeName) {
    HANDLE h = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (h == INVALID_HANDLE_VALUE) { return false; }
    PROCESSENTRY32 pe{}; pe.dwSize = sizeof(pe);
    bool found = false;
    if (::Process32First(h, &pe)) {
        do {
            if (::_stricmp(pe.szExeFile, exeName) == 0) { found = true; break; }
        } while (::Process32Next(h, &pe));
    }
    ::CloseHandle(h);
    return found;
}

struct SimStop {
    volatile LONG flag = 0;                 // 1 = Stop angefordert
    const char*   reason = nullptr;         // Klartext-Grund fuer den Abschlussbericht
    std::string   flagPath = "sim_stop.flag";
    bool          dialog = false;
    bool          watchAgio = false;        // AgIO-Watchdog aktiv?
    bool          sawAgio = false;          // AgIO einmal gesehen -> Watchdog ist scharf
    std::string   agioExe = "AgIO.exe";     // Testbar per SIM_AGIO_NAME (z. B. PING.EXE)
    double        agioGraceS = 5.0;         // Karenz fuer einen AgIO-Neustart
    double        agioGoneS = -1.0;         // Wanduhr, ab wann AgIO fehlte (-1 = laeuft)
    double        lastCheckS = 0.0;
    HANDLE        dlgThread = nullptr;

    void request(const char* why) {
        if (flag == 0) { reason = why; ::InterlockedExchange(&flag, 1); }
    }
    bool wasRequested() const { return flag != 0; }

    static DWORD WINAPI dialogProc(LPVOID self) {
        SimStop* me = (SimStop*)self;
        const int r = ::MessageBoxA(nullptr,
            "AIO-Simulator: Echtzeit-Replay laeuft.\r\n\r\n"
            "    OK           = weiterlaufen lassen\r\n"
            "    Abbrechen    = Fahrt sofort stoppen\r\n\r\n"
            "(Fenster offen lassen - 'Abbrechen' wirkt jederzeit.)",
            "AIO-Simulator - Replay",
            MB_OKCANCEL | MB_ICONINFORMATION | MB_SETFOREGROUND | MB_TOPMOST);
        if (r == IDCANCEL) { me->request("Dialogbox: 'Abbrechen'"); }
        me->dlgThread = nullptr;
        return 0;
    }

    // realtime = der Lauf haengt am Empfaenger (dann greift der AgIO-Watchdog).
    bool begin(int argc, char** argv, bool realtime) {
        g_simStop = this;
        ::DeleteFileA(flagPath.c_str());                    // alte Stop-Datei entfernen
        bool noAgio = false;
        for (int a = 1; a < argc; ++a) {
            if ((std::strcmp(argv[a], "dialog") == 0) ||
                (std::strcmp(argv[a], "box") == 0))    { dialog = true; }
            else if (std::strcmp(argv[a], "noagio") == 0) { noAgio = true; }
        }
        if (std::getenv("SIM_DIALOG") != nullptr) { dialog = true; }
        const char* grace = std::getenv("SIM_AGIO_GRACE");
        if (grace != nullptr) { agioGraceS = std::atof(grace); }
        agioExe = (std::getenv("SIM_AGIO_NAME") != nullptr) ? std::getenv("SIM_AGIO_NAME") : agioExe;
        sawAgio   = simProcessAlive(agioExe.c_str());   // Startet AgIO spaeter, wird es nachgezogen
        watchAgio = realtime && !noAgio;                // Watchdog scharf, sobald AgIO einmal lief
        ::SetConsoleCtrlHandler(ctrlHandler, TRUE);
        if (dialog) {
            DWORD id = 0;
            dlgThread = ::CreateThread(nullptr, 0, dialogProc, this, 0, &id);
        }
        std::printf("STOP: ESC/q | Strg+C | Datei '%s' anlegen%s%s   [%s %s]\n",
                    flagPath.c_str(),
                    watchAgio ? " | AgIO-Watchdog" : "",
                    dialog ? " | Dialogbox" : "",
                    agioExe.c_str(), sawAgio ? "laeuft" : "noch nicht gesehen");
        return true;
    }

    // ~10 Hz aufgerufen: true = sofort aus der Schleife.
    bool tick(double nowS) {
        if (wasRequested()) { return true; }
        if (_kbhit()) {
            const int c = _getch();
            if ((c == 27) || (c == 'q') || (c == 'Q')) { request("Taste ESC/q"); }
        }
        const DWORD attr = ::GetFileAttributesA(flagPath.c_str());
        if ((attr != INVALID_FILE_ATTRIBUTES) && ((attr & FILE_ATTRIBUTE_DIRECTORY) == 0)) {
            request("Stop-Datei");
        }
        if (watchAgio && ((nowS - lastCheckS) >= 1.0)) {
            lastCheckS = nowS;
            if (simProcessAlive(agioExe.c_str())) {
                sawAgio = true; agioGoneS = -1.0;
            } else if (sawAgio && (agioGoneS < 0.0)) {
                agioGoneS = nowS;
                std::printf("SIM: '%s' nicht mehr aktiv - Stop in %.1f s, falls es wegbleibt\n",
                            agioExe.c_str(), agioGraceS);
            } else if ((agioGoneS > 0.0) && ((nowS - agioGoneS) >= agioGraceS)) {
                request("Abnehmer (AgIO) beendet");
            }
        }
        return wasRequested();
    }

    void end() {
        if (dlgThread != nullptr) { ::CloseHandle(dlgThread); dlgThread = nullptr; }
        ::SetConsoleCtrlHandler(ctrlHandler, FALSE);
        g_simStop = nullptr;
    }

    inline static SimStop* g_simStop = nullptr;    // fuer den Ctrl-Handler

private:
    static BOOL WINAPI ctrlHandler(DWORD type) {
        (void)type;
        if (g_simStop != nullptr) { g_simStop->request("Strg+C / Fenster geschlossen"); }
        return TRUE;                               // TRUE: wir beenden selbst (sauber)
    }
};
