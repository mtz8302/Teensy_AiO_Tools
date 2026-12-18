// ---------------------------------------------------------------------------
// tools/sim/main.cpp - Harness der virtuellen Fahrt (Stufe S1).
// Konzept: knowledge/simulator_concept_2026-10-11.md
//
// Ziel dieses ersten Schritts: der Host-Build laeuft, und die ECHTE Bridge
// rechnet eine gerade Fahrt. Noch OHNE Logdatei-Ein-/Ausgabe (kommt in Schritt 3).
//
// Rhythmus (Treue): die Bridge tickt mit 100 Hz (update(dt=0.01)),
// der GNSS-Datensatz wird alle 10 Ticks = 10 Hz erneuert -> setHprArrived(),
// dazwischen altert er (ageBy(10)) - genau wie auf dem Teensy.
// ---------------------------------------------------------------------------
#include "arduino_compat.h"     // MUSS zuerst: FLASHMEM, Serial, millis()
#include "gnss_stub.h"
#include "imu_stub.h"
#include "config_stub.h"
#include "src/HeadingBridge.h"
#include "WheelAngleFusion.h"   // 10-11: der VWAS ist die zweite echte Quelle im Sim
#include "motor_stub.h"         // Encoder/Motor-Ersatz (spielt die Position ein)
#include "PositionHistoryService.h"  // 10-13: der RING (positionHistory.push) - fehlte im Sim
#include "hr_reader.h"
#include "hr_writer.h"      // die ECHTE Klasse (HeadingBridge.cpp)
#include "aog_udp.h"        // S2b: PAOGI -> AgOpenGPS (8888 rein / 9999 raus)
#include "aog_hwmsg.h"      // PGN 221: Hardware-Meldungen (mehrsprachiger Katalog)
#include <cstdio>
#include "sim_stop.h"       // Stop-Wege: Taste / Strg+C / Stop-Datei / AgIO-Watchdog / Dialog
#include <cstring>          // strcmp (Argumente "rt"/"realtime"/"dialog"/"noagio")
#include <cstdlib>          // getenv
#include <ctime>            // std::time/localtime (PGN 221: Uhrzeit) - 2026-11-06f
#include <timeapi.h>        // timeBeginPeriod(1): 1-ms-Sleep (winmm)
// wallNowS() (Wanduhr in Sekunden) kommt aus sim_stop.h.

// Hinweis: `headingBridge` und `gnssProcessor` sind globale Objekte.
// gnssProcessor definieren wir in gnss_stub.cpp. Falls HeadingBridge.cpp das
// globale `headingBridge` NICHT selbst anlegt, meldet der Linker es -> dann hier
// eine Zeile `HeadingBridge headingBridge;` ergaenzen.
// Der VWAS ist ein reines Objekt (kein Singleton) - hier angelegt, damit Harness
// und hr_writer.h darauf zugreifen koennen (10-11).
WheelAngleFusion wheelAngleFusion;
// Eingespeister Nullpunktfehler (SIM_VWAS_ZERO, Grad) - nur fuer die Trim-Verifikation (B7.32).
float g_simZeroOffsetDeg = 0.0f;
// Zeitpunkt (Sekunden ab Log-Null), ab dem der Fehler wirkt. Ein KONSTANTER Fehler ab
// Frame 0 waere vom VWAS nicht zu sehen: sein adoptBootZero() macht die Stellung beim
// Einschalten zum Nullpunkt (B7.7). Realistisch ist der Sprung MITTEN in der Fahrt
// (der Feld-Fall: der Nullpunkt wandert, B8.137).
float g_simZeroAtMs = 0.0f;
// Zusaetzlich eine LANGSAME Wanderung (Grad/s) ab diesem Zeitpunkt. Ein Sprung wird vom
// VWAS zu Recht als Encoder-Ausreisser verworfen (driftInnovationRejectThreshold = 5 Grad);
// der Feld-Fall B8.137 ist genau eine Wanderung (~9 Grad ueber einen Tag).
float g_simZeroDriftDegPerS = 0.0f;
// Wanderung endet hier (Sekunden; 0 = nie). Eine ENDENDE Wanderung ist der saubere Test:
// danach holt der Beobachter sie exakt ein und mdev/mgate muessen auf das Niveau ohne
// Fehler zurueckkehren. Bei endloser Wanderung bleibt eine halbe Fensterlaenge Nachlauf.
float g_simZeroDriftUntilS = 0.0f;
// -1 = Log-Wert benutzen, sonst erzwungener Guidance-Zustand (SIM_VWAS_GUID).
int g_simGuidForce = -1;

static void feedStraight(float tS, float vMps) {
    GNSSProcessor::GNSSData& d = gnssProcessor.mutableData();
    d.isValid = true;  d.hasPosition = true;  d.hasVelocity = true;
    d.fixQuality = 4;  d.numSatellites = 25;  d.hdop = 0.6f;
    d.hasDualHeading = true;  d.headingQuality = 4;  d.uniSolValid = true;
    d.dualHeading = -88.2f;
    d.uniHeadingDeg = -88.2f;   // Basislinie QUER montiert (gemessen -88.2 Grad)          // faehrt nach Norden
    d.dualRoll    = 0.0f;
    d.uniHdgStdDevDeg  = 0.45f;    // sauberer Empfaenger (gemessen 0.32...0.55)
    d.uniPtchStdDevDeg = 0.30f;
    d.baselineLengthM  = 0.711f;   // mechanisch bekannter Antennenabstand
    d.uniLengthM       = 0.711f;
    d.posStdDevLat = 0.01f;  d.posStdDevLon = 0.01f;
    d.speedKnots   = vMps * 1.943844f;
    d.latDir = 'N';  d.lonDir = 'E';
    // Position: nach Norden; NMEA-Form (ddmm.mmmm) grob mitgefuehrt
    static double s_lat = 48.9200000;
    static double s_lastT = 0.0;
    double dT = (double)tS - s_lastT; if ((dT < 0.0) || (dT > 1.0)) dT = 0.0;
    s_lastT = (double)tS;
    s_lat += (double)vMps * dT / 111320.0;   // ODOMETER: stetig auch bei Speed-Wechseln
    const double dLat = s_lat - 48.9200000;
    d.latitude  = 48.9200000 + dLat;
    d.longitude =  9.2700000;
    d.latitudeNMEA  = 4855.20000 + dLat * 60.0;
    d.longitudeNMEA =  916.20000;
}

// nur Diagnose (1-Hz-Zeile): was der Sim als Empfaenger-Geschwindigkeit einspeist.
static float lastRawSpeedMpsSim = 0.0f;

// ---------------------------------------------------------------------------
// PGN 221 ("DD", Hardware-Message) - 2026-11-06f/g
// ---------------------------------------------------------------------------
// Format, Farben und Anzeigedauer stehen in aog_hwmsg.h (dort auch der mehrsprachige
// Meldungskatalog). Hier nur der Transport: AgIO (9999) UND direkt AOG (15555), weil
// AgIO Binaer-PGNs filtert.
// Voraussetzung in AOG: Config -> Display -> "Hardware Messages" EIN, sonst blendet
// AOG das Label gar nicht ein (GUI.Designer.cs: isHardwareMessages = false).
static AogHwMsg  s_hwMsg;
static AogUdp*   s_aogPtr = nullptr;

static void hwTx(const uint8_t* d, int len) {
    if (s_aogPtr == nullptr) { return; }
    // Einmal je Lauf die Rohbytes zeigen - Aufbau gegen den AOG-Parser pruefbar.
    static bool s_dumped = false;
    if (!s_dumped) {
        s_dumped = true;
        std::printf("HWM RAW (%d Bytes):", len);
        for (int i = 0; i < len; ++i) { std::printf(" %02X", d[i]); }
        std::printf("   -> AOG: Text ab Index 7, Laenge len-2 = %d\n", (int)d[4] - 2);
    }
    s_aogPtr->sendToPeer((const char*)d, len);
    s_aogPtr->sendToAogDirect((const char*)d, len);   // an AgIO vorbei
}

// Flankenerkennung wie in der Firmware (AutosteerProcessor::hwEdge) - 2026-11-06h.
// Betreiber-Regel: jede Meldung nur 1x nach dem Auftreten; erneut erst, wenn die Bedingung
// weg war (und nicht sofort wieder, wenn sie nur kurz flattert).
static bool simHwEdge(AogMsgId id, bool cond, uint32_t nowMs) {
    static uint32_t stateBits = 0u;
    static uint32_t offMs[(int)AogMsgId::Count] = {};
    const int i = (int)id;
    const uint32_t bit = (1uL << i);
    if (!cond) { stateBits &= ~bit; offMs[i] = nowMs; return false; }
    if ((stateBits & bit) != 0u) { return false; }
    if ((offMs[i] != 0u) && ((uint32_t)(nowMs - offMs[i]) < 2000u)) { return false; }
    stateBits |= bit;
    return true;
}

int main(int argc, char** argv) {
    (void)argc; (void)argv;
    std::setvbuf(stdout, nullptr, _IONBF, 0);   // Live-Ausgabe (AOG-Diagnose, Log-Datei)

    headingBridge.getConfig().enabled    = true;
    headingBridge.getConfig().wheelbaseM = 2.10f;
    // 2026-11-08: A/B der FELD-Konfiguration. Der Sim setzt sonst feste Werte (2.10 m / 40 Grad
    // / Typ 2) und kann die im Feld wirksamen Werte nicht nachbilden. Diese Schalter setzen
    // BEIDE Seiten (Bridge-Config und weiter unten die VWAS-Config), damit Modell,
    // Knick-Schaetzer und Basislinien-Test dieselbe Maschine sehen.
    if (const char* e = std::getenv("SIM_WHEELBASE")) {
        headingBridge.getConfig().wheelbaseM = (float)std::atof(e);
        std::printf("SIM: Radstand = %.2f m\n", (double)headingBridge.getConfig().wheelbaseM);
    }
    if (const char* e = std::getenv("SIM_BASE_REF_M")) {
        headingBridge.getConfig().physicalBaselineM = (float)std::atof(e);
        std::printf("SIM: Basislinien-REFERENZ = %.3f m\n", (double)headingBridge.getConfig().physicalBaselineM);
    }
    if (const char* e = std::getenv("SIM_DUAL_OFFSET")) {
        headingBridge.getConfig().dualHeadingOffsetDeg = (float)std::atof(e);
        std::printf("SIM: Dual-Offset = %.1f Grad\n", (double)headingBridge.getConfig().dualHeadingOffsetDeg);
    }
    // SIM-EXPERIMENT (2026-11-06, Knicklenker-Testmaeher): die Ausgangs-Begrenzer sind
    // Traktor-Werte. Die Maschine dreht bei 1 m/s rund 95 Grad/s (R_min 0,6 m), erlaubt
    // waren hier nur 20 (Rampe) bzw. 30 (Snap) - die Ausgabe kann der Wende nicht folgen.
    if (const char* lrEnv = std::getenv("SIM_LIVE_RAMP")) {
        headingBridge.getConfig().liveRampDegPerS = (float)std::atof(lrEnv);
        headingBridge.getConfig().outSnapRateDegS = 150.0f;
        std::printf("SIM: liveRamp=%0.0f Grad/s, snap=150 Grad/s\n", (double)headingBridge.getConfig().liveRampDegPerS);
    }

    // 10-18: gleitender Durchschnitt der Heading-Quelle per Umgebungsvariable testen.
    if (const char* maEnv = std::getenv("SIM_MA_MS")) {
        headingBridge.getConfig().outMaMs = (uint32_t)std::atoi(maEnv);
        std::printf("SIM: Heading-MA = %lu ms\n", (unsigned long)headingBridge.getConfig().outMaMs);
    }
    // 2026-11-06: drehrateabhaengige MA-Breite (Stillstand glaetten, Kurve nicht).
    if (const char* v = std::getenv("SIM_MA_LO")) {
        headingBridge.getConfig().outMaRateLoDegS = (float)std::atof(v);
    }
    if (const char* v = std::getenv("SIM_MA_HI")) {
        headingBridge.getConfig().outMaRateHiDegS = (float)std::atof(v);
    }
    if (std::getenv("SIM_MA_LO") || std::getenv("SIM_MA_HI")) {
        std::printf("SIM: MA-Daempfung nach Drehrate lo=%.1f hi=%.1f Grad/s\n",
                    (double)headingBridge.getConfig().outMaRateLoDegS,
                    (double)headingBridge.getConfig().outMaRateHiDegS);
    }
    // --- VWAS im Sim (10-11) -------------------------------------------------
    // Zweite ECHTE Quelle: der Encoder wird aus dem geloggten Lenkwinkel gespeist
    // (inverse Umrechnung), damit die Kette Encoder -> VWAS -> wheel angle ->
    // Bridge vollstaendig replayt wird und der TRIM pruefbar ist (B7.20/B7.21).
    // cpd aus B9.3 (der 09-08-Log impliziert ~21,5 counts/deg; 100 war 4,7x zu gross).
    {
        WheelAngleFusion::Config& vc = wheelAngleFusion.getConfig();
        vc.countsPerDegree   = 21.5f;
        vc.wheelbase         = 2.10f;
        vc.maxSteeringAngle  = 40.0f;
        // 2026-11-07: EXPLIZIT setzen. Die Firmware-Defaults sind jetzt Traktor-Werte
        // (vehicleType 0), der Sim bildet aber den Maeher ab - ohne diese Zeile wuerde
        // er als Ackermann rechnen und die Knicklenker-Schaetzung nie laufen.
        vc.vehicleType       = 2u;
        // 2026-11-08: Radstand und max. Lenkwinkel ebenfalls per Umgebungsvariable, damit der
        // Replay die Feld-Konfiguration (2.14/45, Typ 0) und die richtige (0.92/75, Typ 2)
        // gegeneinander fahren kann.
        if (const char* e = std::getenv("SIM_WHEELBASE")) { vc.wheelbase = (float)std::atof(e); }
        if (const char* e = std::getenv("SIM_MAX_STEER")) {
            vc.maxSteeringAngle = (float)std::atof(e);
            std::printf("SIM: max. Lenkwinkel = %.0f Grad\n", (double)vc.maxSteeringAngle);
        }
        // vc.invertEncoder  = false;   // 2026-11-06: static constexpr seit dem VWAS-Refactor
        //                              (Schritt 2b) - die Zuweisung ist nicht mehr erlaubt.
        vc.cpdCalibrated     = true;    // im Sim bewusst gesetzt: wir wollen den TRIM sehen
        vc.zeroTrimEnable    = true;
        // --- Fehler-Einspeisung fuer die Trim-Verifikation (10-11, B7.32) -------
        // SIM_VWAS_ZERO=<Grad> verschiebt den Encoder um diesen Betrag: der VWAS
        // meldet den Lenkwinkel dann um diesen Fehler falsch, sein Beobachter sieht
        // ihn (er darf wegen Guidance nicht trimmen, B7.15) und die BRIDGE muss ihn
        // fuer ihr Modell ausgleichen. SIM_VWAS_TRIM_OFF=1 schaltet nur die Bridge
        // auf PASSIV (Gegenprobe).
        {
            const char* z = std::getenv("SIM_VWAS_ZERO");
            if (z) { g_simZeroOffsetDeg = (float)std::atof(z); std::printf("SIM: VWAS-Nullpunktfehler %+.2f Grad eingespeist\n", (double)g_simZeroOffsetDeg); }
            const char* za = std::getenv("SIM_VWAS_ZERO_AT");
            if (za) { g_simZeroAtMs = (float)(std::atof(za) * 1000.0); std::printf("SIM: ... wirksam ab %.1f s\n", (double)(g_simZeroAtMs / 1000.0)); }
            const char* zd = std::getenv("SIM_VWAS_DRIFT");
            if (zd) { g_simZeroDriftDegPerS = (float)std::atof(zd); std::printf("SIM: Nullpunkt wandert mit %+.3f Grad/s\n", (double)g_simZeroDriftDegPerS); }
            const char* zu = std::getenv("SIM_VWAS_DRIFT_UNTIL");
            if (zu) { g_simZeroDriftUntilS = (float)std::atof(zu); std::printf("SIM: ... bis %.1f s\n", (double)g_simZeroDriftUntilS); }
            // SIM_VWAS_GUID=1 erzwingt Guidance. WICHTIG: die 10-11-Logs wurden laut
            // Spalte `guid` ALLE mit guidance=0 gefahren - dann trimmt der VWAS selbst
            // (nicht blockiert) und die Bridge braucht den Trim NICHT. Genau der
            // Ziel-Fall (Guidance aktiv -> ZO_BLOCKED, B7.15) fehlt in den Logs
            // und wird hier erzeugt.
            const char* zg = std::getenv("SIM_VWAS_GUID");
            if (zg) { g_simGuidForce = (int)std::atoi(zg); std::printf("SIM: Guidance erzwungen = %d\n", g_simGuidForce); }
            if (std::getenv("SIM_VWAS_TRIM_OFF")) {
                headingBridge.getConfig().vwasTrimInModel = false;
                std::printf("SIM: Bridge-Trim AUS (SIM_VWAS_TRIM_OFF) - reine Beobachtung\n");
            }
            // A10 (10-11): Gegenprobe - Glaettungsstaerke nur nach Tempo/Lenkwinkel
            // (wie vor A10), damit im Sim "vorher gegen nachher" messbar ist.
            if (std::getenv("SIM_A10_OFF")) {
                headingBridge.getConfig().outNoiseAdaptive = false;
                std::printf("SIM: A10-Stufe AUS (SIM_A10_OFF) - Glaettung nur nach Tempo/Lenkwinkel\n");
            }
            // A10-Schicht 1 (10-11): physikalischer Zaun auf der Ausgabe. k wird gemessen -
            // SIM_FENCE_K=<k> setzt den Faktor fuer diesen Lauf (0 = aus, Standard).
            {
                const char* fk = std::getenv("SIM_FENCE_K");
                if (fk) {
                    headingBridge.getConfig().outFenceK = (float)std::atof(fk);
                    std::printf("SIM: Ausgabe-Zaun k=%.2f (0 = aus)\n",
                                (double)headingBridge.getConfig().outFenceK);
                }
            }
            // A10/10-11: Gegenprobe - Vorhalt OHNE die Vertrauenspruefung (wie vor dem Fix).
            if (std::getenv("SIM_LEAD_ANY")) {
                headingBridge.getConfig().outLeadNeedsWheelTrust = false;
                std::printf("SIM: Vorhalt ohne Lenkwinkel-Vertrauenspruefung (SIM_LEAD_ANY)\n");
            }
            // 2026-11-06: A/B fuer die Schranke bei guter Datenlage und fuer k (sigma-Faktor).
            //   SIM_FENCE_OPEN=0  -> Ausgangs-Schranke bleibt geschlossen (Standard im A/B)
            //   SIM_ART_K=<k>     -> k*sigma in der Schranke (Standard 3)
            {
                const char* fo = std::getenv("SIM_FENCE_OPEN");
                if (fo) {
                    headingBridge.getConfig().outFenceOpenWhenGood = (std::atoi(fo) != 0);
                    std::printf("SIM: Schranke bei guter Datenlage %s (SIM_FENCE_OPEN)\n",
                                headingBridge.getConfig().outFenceOpenWhenGood ? "WEIT OFFEN" : "geschlossen");
                }
                const char* ab = std::getenv("SIM_ART_BOUND");
                if (ab) {
                    headingBridge.getConfig().artEstBoundEnabled = (std::atoi(ab) != 0);
                    std::printf("SIM: Knickwinkel in der Schranke %s (SIM_ART_BOUND)\n",
                                headingBridge.getConfig().artEstBoundEnabled ? "AN" : "AUS");
                }
                const char* ak = std::getenv("SIM_ART_K");
                if (ak) {
                    headingBridge.getConfig().artEstSigmaScale = (float)std::atof(ak);
                    std::printf("SIM: Schranke k*sigma mit k=%.2f (SIM_ART_K)\n",
                                (double)headingBridge.getConfig().artEstSigmaScale);
                }
                // 2026-11-06f: A/B fuer die Ratenbegrenzung des ANGEWANDTEN gamma/2.
                const char* aa = std::getenv("SIM_ART_APPLY");
                if (aa) {
                    headingBridge.getConfig().artEstApplyRateDegS = (float)std::atof(aa);
                    std::printf("SIM: gamma/2-Anwendungsrate = %.0f Grad/s\n",
                                (double)headingBridge.getConfig().artEstApplyRateDegS);
                }
                // 2026-11-07: A/B fuer den SCHRITT-Begrenzer der Ausgabe (B10.90). Der Deckel
                // ist kinematicRateBoundDegS() * outResidRateFactor, also v*tan(delta)/L * Faktor.
                // Frage: ist Faktor 1.0 ("genau das, was die Maschine physikalisch kann") zu
                // streng, wenn delta aus dem BERECHNETEN Knick kommt? Messgroesse im HR-Log:
                // out_lim (Anteil geklemmter Frames) und az_out gegen att_hdg_deg im Kurvenfenster.
                const char* rf = std::getenv("SIM_OUT_RESID_FACTOR");
                if (rf) {
                    headingBridge.getConfig().outResidRateFactor = (float)std::atof(rf);
                    std::printf("SIM: Schritt-Begrenzer outResidRateFactor = %.2f (SIM_OUT_RESID_FACTOR)\n",
                                (double)headingBridge.getConfig().outResidRateFactor);
                }
                const char* mm = std::getenv("SIM_OUT_MA_MS");
                if (mm) {
                    headingBridge.getConfig().outMaMs = (uint32_t)std::atoi(mm);
                    std::printf("SIM: Ausgabe-Boxcar outMaMs = %u ms (SIM_OUT_MA_MS, 0 = AUS)\n",
                                (unsigned)headingBridge.getConfig().outMaMs);
                }

            }
        }
        // B10.51: die Bridge liest vehicleType/wheelbase aus der VWAS-Config (dort landet der
    // vehicle.xml-Import). Im Sim muss der Zeiger dafuer gesetzt sein, sonst sieht sie nichts.
    wheelAngleFusionPtr = &wheelAngleFusion;
    if (const char* piv = std::getenv("SIM_ANT_PIVOT")) {
        configManager.setBridgeAntennaPivotM((float)std::atof(piv), true);
        std::printf("SIM: Antennen-Vorlauf (antennaPivot) = %.2f m\n",
                    (double)configManager.getBridgeAntennaPivotM());
    }
    if (const char* vt = std::getenv("SIM_VEH_TYPE")) {
        wheelAngleFusion.getConfig().vehicleType = (uint8_t)std::atoi(vt);
        std::printf("SIM: vehicleType = %u\n", (unsigned)wheelAngleFusion.getConfig().vehicleType);
    }
    if (!wheelAngleFusion.init(&g_motorStub, &gnssProcessor, &imuProcessor)) {
            std::printf("WARN: VWAS init fehlgeschlagen\n");
        }
        // Der Nullpunkt wird NICHT hier gesetzt: erst nach dem Lesen des Logs steht
        // fest, ob die Fahrt kalt begann (Bootsequenz im Log) oder schon mit einem
        // GELERNTEN Nullpunkt lief (siehe Block "VWAS-Zustand beim Start" unten).
    }
    headingBridge.init();
    // 2026-11-08: NACH init(), weil init() physicalBaselineM und dualHeadingOffsetDeg aus dem
    // ConfigManager ueberschreibt - vorher gesetzt waeren SIM_BASE_REF_M/SIM_DUAL_OFFSET
    // wirkungslos (gemessen: baseline_dev blieb bei 15,8 %, obwohl 0.85 gesetzt war).
    if (const char* e = std::getenv("SIM_BASE_REF_M")) {
        headingBridge.getConfig().physicalBaselineM = (float)std::atof(e);
        std::printf("SIM: Basislinien-REFERENZ (nach init) = %.3f m\n", (double)headingBridge.getConfig().physicalBaselineM);
    }
    if (const char* e = std::getenv("SIM_DUAL_OFFSET")) {
        headingBridge.getConfig().dualHeadingOffsetDeg = (float)std::atof(e);
        std::printf("SIM: Dual-Offset (nach init) = %.1f Grad\n", (double)headingBridge.getConfig().dualHeadingOffsetDeg);
    }
    // B10.97: Glaettung des Knickwinkels messbar machen (A/B ohne Neuuebersetzen).
    if (const char* e = std::getenv("SIM_ART_TAU")) {
        headingBridge.getConfig().artEstTauS = (float)std::atof(e);
        std::printf("SIM: Knick-Tiefpass tau = %.2f s\n", (double)headingBridge.getConfig().artEstTauS);
    }
    if (const char* e = std::getenv("SIM_ART_AVG_N")) {
        headingBridge.getConfig().artEstAvgN = (uint8_t)std::atoi(e);
        std::printf("SIM: Knick-Mittelwert ueber %u Werte (%.0f ms bei 100 Hz)\n",
                    (unsigned)headingBridge.getConfig().artEstAvgN,
                    (double)headingBridge.getConfig().artEstAvgN * 10.0);
    }

    positionHistory.init();        // 10-13: Ring vor dem ersten Fix initialisieren

    const float v = 2.5f;
    static float s_course = 0.0f;
    std::vector<HrRecord> s_recs; bool s_replay = (argc > 1) && readHrLog(argv[1], s_recs); size_t s_idx = 0;
    if (s_replay) std::printf("REPLAY: %u Saetze aus %s\n", (unsigned)s_recs.size(), argv[1]);
// --- VWAS-Zustand beim Start (10-11, Betreiber-Hinweis) -----------------------
// Nicht jedes Log startet kalt: die "0"-Logs enthalten die Teensy-Startsequenz
// (der Strom war weg), andere beginnen MITTEN in der Fahrt - dort hatte die
// Maschine schon einen GELERNTEN Nullpunkt. Den uebernehmen wir aus dem Log
// (Spalte enc_off, seit 10-11 vorhanden). Sonst zwingt der Sim die Bridge in
// einen Zustand, den es in dieser Fahrt nie gab (Qualitaet 0 -> Modell-Gate aus).
bool bootedInLog = false;
{
    FILE* bf = (argc > 1) ? std::fopen(argv[1], "rb") : nullptr;
    if (bf) {
        char head[20000];
        const size_t hn = std::fread(head, 1, sizeof(head) - 1, bf);
        head[hn] = 0;
        std::fclose(bf);
        bootedInLog = (std::strstr(head, "HeadingBridge ENABLED") != nullptr) ||
                      (std::strstr(head, "VWAS cfg OK") != nullptr) ||
                      (std::strstr(head, "Nullpunkt = Stellung beim Einschalten") != nullptr);
    }
}
static uint8_t guidScen = 1;    // Guidance des Feldes (Spalte 51); Default: es wurde gelenkt
if (s_replay && !s_recs.empty()) {
    guidScen = s_recs[0].guid ? 1 : 0;
    if (bootedInLog || !s_recs[0].hasVwasCols) {
        wheelAngleFusion.adoptBootZero();
        std::printf("VWAS: KALTSTART%s (Nullpunkt = Stellung beim Einschalten)\n",
                    bootedInLog ? " - Bootsequenz im Log" : " - Log ohne VWAS-Spalten");
    } else {
        wheelAngleFusion.setEncoderOffsetDirect(s_recs[0].encOff);
        std::printf("VWAS: Nullpunkt aus dem LOG uebernommen: off=%.2f Grad (Log begann mitten in der Fahrt)\n",
                    (double)s_recs[0].encOff);
    }
}   // Kurs-Zustand: nach der Kurve bleibt er STEHEN   // Startszene: gerade 2,5 m/s
    // Virtuelles Log: >HR,...< je Satz - exakt das Format der echten Logs (Drop-in).
    FILE* s_out = nullptr;
    // 2026-11-07: In der SZENARIO-Fahrt gibt es kein argv[2] fuer die HR-Datei (dort ist argv[2]
    // die AOG-Ziel-IP, s. s_aogFb unten). Fuer A/B-Vergleiche einer gescripteten Fahrt - genau
    // dafuer ist das Szenario da - laesst sich die Ausgabe jetzt per SIM_HR_OUT setzen.
    const char* hrOutEnv = std::getenv("SIM_HR_OUT");
    if (s_replay && (argc > 2)) {
        s_out = std::fopen(argv[2], "wb");            // "wb": KEINE CRLF-Uebersetzung
        if (!s_out) { std::printf("WARN: konnte '%s' nicht schreiben\n", argv[2]); }
    } else if (!s_replay && hrOutEnv) {
        s_out = std::fopen(hrOutEnv, "wb");
        if (s_out) { std::printf("VIRT-LOG (Szenario) -> %s\n", hrOutEnv); }
        else { std::printf("WARN: konnte '%s' nicht schreiben\n", hrOutEnv); }
    }

    // S2b: AgOpenGPS live. Replay: 3. Argument = Fallback-IP; Szenario: 2. Argument.
    AogUdp s_aog;
    const char* s_aogFb = s_replay ? ((argc > 3) ? argv[3] : "127.0.0.1")
                                   : ((argc > 2) ? argv[2] : "127.0.0.1");
    // "nofeed" (oder SIM_NOFEED=1): KEIN AOG-Feed. Dann ist auch s_rt false (Z. 89) und das
    // Replay laeuft so schnell wie die CPU erlaubt (gemessen Faktor ~16: ~10 s fuer 155 s Log).
    // Gedacht fuer Regression/Batch-Replays mehrerer Logs. Der Live-Feed bleibt der Default.
    bool s_noFeed = (std::getenv("SIM_NOFEED") != nullptr);
    for (int a = 1; a < argc; ++a) {
        if (std::strcmp(argv[a], "nofeed") == 0) { s_noFeed = true; }
    }
    const bool s_aogOn = s_noFeed ? false : s_aog.begin(s_aogFb);
    // PGN 221 (Hardware-Meldungen): Transport anschliessen und Sprache setzen.
    // SIM_LANG=de|en (Default de) - der Index passt zu WebLanguage der Firmware.
    if (s_aogOn) {
        s_aogPtr = &s_aog;
        const char* lg = std::getenv("SIM_LANG");
        const AogMsgLang lang = (lg && ((lg[0] == 'e') || (lg[0] == 'E')))
                              ? AogMsgLang::EN : AogMsgLang::DE;
        s_hwMsg.begin(hwTx, lang);
        std::printf("HWM: Hardware-Meldungen AN, Sprache=%s\n",
                    (lang == AogMsgLang::DE) ? "DE" : "EN");
    }

    // ECHTZEIT (10 Hz PAOGI wie ein echter Empfaenger):
    //   Ein blosses Sleep(10) je Tick haengt an der Windows-Timer-Granularitaet
    //   (~15 ms) -> real nur ~64 Hz und PAOGI ~6 Hz. Darum wird JEDER Tick gegen
    //   die Log-Zeitachse gestellt: Sollzeit = t_ms des aktuellen Satzes ab
    //   Log-Nullpunkt; der Rest bis zur Wanduhr wird geschlafen (driftfrei).
    bool s_rt = s_aogOn;                                   // AOG-Feed ist immer Echtzeit
    for (int a = 1; a < argc; ++a) {
        if ((std::strcmp(argv[a], "rt") == 0) || (std::strcmp(argv[a], "realtime") == 0)) { s_rt = true; }
    }
    if (std::getenv("SIM_RT") != nullptr) { s_rt = true; }
    if (s_rt) { timeBeginPeriod(1); }                      // 1-ms-Timer fuer 100 Hz
    const uint32_t s_t0Ms  = s_recs.empty() ? 0u : s_recs[0].tMs;    // Log-Nullpunkt
    const double   s_wall0 = wallNowS();
    if (s_rt) {
        std::printf("ECHTZEIT: an (%s)%s\n", s_aogOn ? "AOG-Feed" : "SIM_RT/rt",
                    s_replay ? ", 100-Hz-Takt an der Log-Zeitachse" : ", Szenario-Zeitachse");
    }
    SimStop s_stop;                                        // Stop-Wege, siehe sim_stop.h
    s_stop.begin(argc, argv, s_rt);

    for (int tick = 0; tick < 400000; ++tick) {          // 100 Hz Ticks (10 s Szenario, Replay = Logzeit)
        g_simNowMs += 10u;
        float vScen = v; float wheelScen = 0.0f;
        if ((tick % 10) == 0) {                        // 10 Hz: neuer Satz
            const float ts = g_simNowMs * 0.001f;
            vScen = v; wheelScen = 0.0f;
            if (s_replay && (s_idx < s_recs.size())) {
                const HrRecord& rr = s_recs[s_idx++];
                // Feld-Qualitaet + Guidance einspeisen (genau wie AutosteerProcessor es tut):
                // damit verhaelt sich die Bridge wie in der Fahrt, unabhaengig davon, ob der
                // Sim-VWAS schon gelernt hat (wq = Spalte 56, guid = Spalte 51).
                headingBridge.setWheelAngleQuality((float)rr.wq);
                guidScen = rr.guid ? 1 : 0;
                g_simNowMs = rr.tMs;                  // Zeitachse des ECHTEN Empfaengers
                GNSSProcessor::GNSSData& d2 = gnssProcessor.mutableData();
                d2.isValid=true; d2.hasPosition=true; d2.hasVelocity=true;
                d2.latitude=rr.lat; d2.longitude=rr.lon; d2.latitudeNMEA=rr.lat; d2.longitudeNMEA=rr.lon;
                d2.latDir=(char)78; d2.lonDir=(char)69;
                d2.fixQuality=rr.fixQ; d2.numSatellites=rr.sats; d2.hdop=rr.hdop;
                d2.headingQuality=rr.qf; d2.uniSolValid=(rr.fixQ>0);
                d2.hasDualHeading=((rr.qf>0)&&(rr.uniHdgSdDeg>0.0f));
                d2.dualHeading=rr.dualHeading; d2.dualRoll=rr.dualRoll; d2.headingTrue=rr.cogDeg;
                // ---- EXPERIMENT 2026-11-09 (nur Sim, NICHT die Firmware) -------------------
                // Median-Fenster auf der ROHEN Dual-Lage, VOR allen Gates der Bridge.
                // SIM_HDG_MED=0 aus (Default), 3/5/7 = Fensterbreite. KAUSAL (nur Vergangenheit,
                // (N-1)/2 Frames Verzoegerung), wrap-sicher relativ zum neuesten Wert.
                // Gemessen im Feldlog: med5 = 34 ms Nachlauf, Kurvenfehler p90 0,6...1,0 Grad,
                // Heading-Rate p90 15,3 -> 6,3 Grad/s ohne Treueverlust.
                {
                    static int   hdgMedN   = -1;
                    static float hdgMedBuf[9] = {0};
                    static int   hdgMedIdx = 0;
                    if (hdgMedN < 0) {
                        const char* e = getenv("SIM_HDG_MED");
                        hdgMedN = e ? atoi(e) : 0;
                        if (hdgMedN > 9) { hdgMedN = 9; }
                        if (hdgMedN > 0 && hdgMedN < 3) { hdgMedN = 3; }
                    }
                    if (hdgMedN >= 3) {
                        const float raw = d2.dualHeading;
                        hdgMedBuf[hdgMedIdx % 9] = raw;
                        hdgMedIdx++;
                        int cnt = (hdgMedIdx < hdgMedN) ? hdgMedIdx : hdgMedN;
                        float dv[9];
                        for (int i = 0; i < cnt; ++i) {
                            int ix = (hdgMedIdx - 1 - i) % 9; if (ix < 0) { ix += 9; }
                            float x = hdgMedBuf[ix] - raw;
                            while (x > 180.0f)  { x -= 360.0f; }
                            while (x < -180.0f) { x += 360.0f; }
                            dv[i] = x;
                        }
                        for (int a = 1; a < cnt; ++a) {          // Einfuegesortierung
                            const float k = dv[a]; int b = a - 1;
                            while (b >= 0 && dv[b] > k) { dv[b + 1] = dv[b]; --b; }
                            dv[b + 1] = k;
                        }
                        float out = raw + dv[cnt / 2];
                        while (out > 360.0f) { out -= 360.0f; }
                        while (out < 0.0f)   { out += 360.0f; }
                        d2.dualHeading = out;
                    }
                }
                d2.uniHdgStdDevDeg=rr.uniHdgSdDeg; d2.uniPtchStdDevDeg=rr.uniPtchSdDeg;
                d2.uniLengthM=rr.uniLenM; d2.uniHeadingDeg=rr.uniHdgDeg; d2.uniPitchDeg=rr.uniPitchDeg;
                d2.baselineLengthM=rr.baselineM; d2.posStdDevLat=rr.posSigmaM; d2.posStdDevLon=rr.posSigmaM;
                // Fehlerinjektion fuer die AKTIVE Referenzpruefung (10-11): SIM_BASE_M setzt
                // die vom Empfaenger geloeste Laenge auf einen anderen Wert als die feste
                // Referenz (0,711 m) -> die Bridge muss den Widerspruch melden und
                // baselineRefSuspect setzen.
                {
                    static const char* baseEnv = getenv("SIM_BASE_M");
                    if (baseEnv) d2.baselineLengthM = (float)atof(baseEnv);
                }
                // WICHTIG (10-11): speedKnots MUSS gesetzt werden, sonst sendet PAOGI
                // Feld 11 = 0.000 und AgOpenGPS zeigt keine Geschwindigkeit an.
                d2.speedKnots = rr.vMps * 1.943844f;      // m/s -> kn, wie in der Firmware
                vScen=rr.vMps; wheelScen=rr.wheelDeg;
                lastRawSpeedMpsSim = vScen;   // nur Diagnose (1-Hz-Zeile)
                gnssProcessor.setHprArrived(); gnssProcessor.setUniArrived();
                gnssProcessor.setPositionArrived(); gnssProcessor.setVtgArrived();
            } else {
            feedStraight(ts, vScen);
            }
            if (!s_replay) {
            GNSSProcessor::GNSSData& dd = gnssProcessor.mutableData();
            { const float cc = s_course - 88.2f; const float cTmp = (cc < 0.0f) ? (cc + 360.0f) : cc;
              dd.dualHeading = cTmp; dd.uniHeadingDeg = cTmp; dd.headingTrue = s_course; }
            if (ts >= 10.0f && ts < 20.0f) {            // SZENE: Lage faellt aus (Bruecke/Baum)
                dd.hasDualHeading = false; dd.uniSolValid = false; dd.headingQuality = 0;
            } else if (ts >= 25.0f && ts < 35.0f) {     // SZENE: 90-Grad-Kurve Nord->Ost
                s_course = 90.0f * ((ts - 25.0f) / 10.0f);   // Kurs waechst, bleibt danach stehen
                wheelScen = 5.0f;
            } else if (ts >= 45.0f) {                   // SZENE: Schleichfahrt + LAGE-FALTUNG
                vScen = 0.055f; feedStraight(ts, vScen);
                if ((((int)(ts * 5.0f)) % 2) == 0) { dd.dualHeading = dd.dualHeading + 160.0f; dd.uniHeadingDeg = dd.dualHeading; }
            } else if (ts >= 35.0f) {                   // SZENE: 60 km/h gerade
                vScen = 1.67f + 1.66f * ((ts - 35.0f) / 10.0f);  // KERN: 6 -> 12 km/h Rampe (S-B-Stufen!)
            }
            }   // Ende Szenario-Overlay (nur Szenario-Fahrt)
            gnssProcessor.setHprArrived();
            gnssProcessor.setVtgArrived();
        } else {
            gnssProcessor.ageBy(10u);
        }
        // --- VWAS je Tick (100 Hz wie in der Firmware) -------------------------
        // Encoder aus dem Log (inverse Umrechnung: counts = Winkel*cpd), dann die
        // Kette schliessen: die Bridge bekommt den FUSED-Winkel des VWAS.
        // setZeroTrimPermissions: in den 10-11-Logs wurde mit Autosteer gefahren
        // -> guidance = true. Damit ist der Trim im VWAS BLOCKIERT (observe-only,
        // B7.15) - genau die Situation, die die Bridge ausnutzen soll (B7.21).
        // Wirksamer Nullpunktfehler: konstanter Anteil + langsame Wanderung (ab g_simZeroAtMs).
        const float zeroErrDeg = (g_simNowMs >= g_simZeroAtMs)
            ? (g_simZeroOffsetDeg + g_simZeroDriftDegPerS *
               (float)(((g_simZeroDriftUntilS > 0.0f) && (g_simNowMs > g_simZeroDriftUntilS * 1000.0f))
                       ? (g_simZeroDriftUntilS * 1000.0f - g_simZeroAtMs)
                       : (g_simNowMs - g_simZeroAtMs)) * 0.001f)
            : 0.0f;
        // 2026-10-25 (REPLAY-FIX, Betreiber-Hinweis "in den Logs ist der Lenkwinkel enthalten"):
        // Der Log traegt den KORRIGIERTEN Lenkwinkel - im Feld gilt nachgewiesen
        // wheel_deg = enc_deg - enc_off (7-50: -20,63 - (-25,54) = 4,91 Grad).
        // Der VWAS rechnet fusedAngle = encoderAngle - encoderOffset (WheelAngleFusion.cpp:844).
        // Damit der Replay denselben Winkel ergibt, muss der ENCODER den Offset enthalten:
        //     enc = wheel + offset
        // Vorher wurde wheelScen direkt als Encoder eingespeist -> der Offset wurde ein
        // ZWEITES Mal abgezogen (gemessen: wheel 30,47 statt 4,91 Grad, genau |off|).
        // Folgen des Fehlers: Modellrate falsch (Halten-Drift 0 statt 13,6 Grad), Lenkwinkel-
        // Daempfer des MA dauerhaft aktiv, Weg/Zeit-Geschwindigkeit anders (pc_ok 378 statt 226).
        g_motorStub.setCountsFromDeg(wheelScen + wheelAngleFusion.getEncoderOffset() + zeroErrDeg,
                                     wheelAngleFusion.getConfig().countsPerDegree);
        wheelAngleFusion.setZeroTrimPermissions(((g_simGuidForce >= 0) ? (g_simGuidForce != 0) : (guidScen != 0)),
                                                false /*AOG-Zero: im Sim unbekannt*/);
        wheelAngleFusion.update(0.01f);
        // --- VWAS-Beobachter in die Bridge pushen (10-11) ------------------------
        // In der FIRMWARE macht das AutosteerProcessor; im Sim muss es der Harness
        // tun, sonst sieht die Bridge den Trim nie (wheelObs.valid bleibt false).
        {
            HeadingBridge::Status::WheelObs w;
            const WheelAngleFusion::ZeroObserverStatus zs = wheelAngleFusion.getZeroObserverStatus();
            w.encRaw        = wheelAngleFusion.getRawCounts();
            w.encoderDeg    = wheelAngleFusion.getEncoderAngle();
            w.offDeg        = wheelAngleFusion.getEncoderOffset();
            w.residualDeg   = zs.residualDeg;
            w.gainDegPerDeg = zs.gainDegPerDeg;
            w.gpsAngleDeg   = wheelAngleFusion.getGPSAngle();
            w.cpdAog        = (float)wheelAngleFusion.getAogCountsPerDegree();
            w.aogWasOff     = (float)wheelAngleFusion.getAogWasOffset();
            w.rollMeanDeg   = zs.rollMeanDeg;
            w.acquireRate   = zs.acquireRateDegPerSec;
            w.zoState       = zs.state;
            w.fits          = zs.fits;
            w.aogZero       = (guidScen != 0);
            w.valid         = true;
            headingBridge.setWheelObserver(w);
        }
        // --- FEINDIAGNOSE (10-11, B7.30): WANN kippt die Bridge? --------------
        // Erste 24 Ticks einzeln: Zustand, Ablehnungsgrund und die Ankunftszaehler.
        // Damit sieht man, ob die Bridge schon vor dem ersten Satz kaputt ist
        // (Static-Init/Layout) oder erst beim ersten frame-Wechsel.
        if (!s_rt && (tick < 24)) {
            const HeadingBridge::Status& bs = headingBridge.getStatus();
            const GNSSProcessor::GNSSData& gd = gnssProcessor.getData();
            std::printf("T%3d t=%.3f v=%.2f wheel=%.2f | %s/%s rej=%s | hpr=%lu age=%lu poscnt=%lu uni=%lu | qf=%u dual=%d sd=%.2f att=%.1f roll=%.1f\n",
                        tick, (double)(g_simNowMs * 0.001), (double)vScen, (double)wheelScen,
                        HeadingBridge::stateName(bs.state), HeadingBridge::sourceName(bs.source),
                        HeadingBridge::reasonName(bs.lastReject),
                        (unsigned long)gnssProcessor.getHprCount(),
                        (unsigned long)gnssProcessor.getHprAgeMs(),
                        (unsigned long)gnssProcessor.getPositionCount(),
                        (unsigned long)gnssProcessor.getUniCount(),
                        (unsigned)gd.headingQuality, (int)(gd.hasDualHeading ? 1 : 0),
                        (double)gd.uniHdgStdDevDeg, (double)gd.dualHeading, (double)gd.dualRoll);
            std::printf("      mask=0x%04X (Bit4=%d)  bridgeEnable=%d  wqThresh=%d  rejNr=%d | hbPtr=%p sizeof(GNSSData)=%u\n",
                        (unsigned)headingBridge.getConfig().headingQualityMask,
                        (int)((headingBridge.getConfig().headingQualityMask & (1u << 4)) ? 1 : 0),
                        (int)(headingBridge.getConfig().enabled ? 1 : 0),
                        (int)headingBridge.getConfig().wheelQualityLowPct,
                        (int)headingBridge.getStatus().lastReject,
                        (const void*)&gnssProcessor, (unsigned)sizeof(GNSSProcessor::GNSSData));
        }
        if (!s_rt && (tick % 200) == 0) {            std::printf("VWAS t=%.1fs v=%.2f  fused=%.2f enc=%.2f off=%.2f q=%.0f state=%u fits=%u res=%.2f\n",
                        (double)(millis() / 1000.0), vScen, (double)wheelAngleFusion.getFusedAngle(),
                        (double)wheelAngleFusion.getEncoderAngle(),
                        (double)wheelAngleFusion.getEncoderOffset(),
                        (double)wheelAngleFusion.getAngleQuality(),
                        (unsigned)wheelAngleFusion.getZeroObserverStatus().state,
                        (unsigned)wheelAngleFusion.getZeroObserverStatus().fits,
                        (double)wheelAngleFusion.getZeroObserverStatus().residualDeg);
        }
            // WICHTIG (2026-10-12): EXAKT wie die Firmware aufrufen - AutosteerProcessor ruft
            // update(0.01f, steerAngleDeg) mit ZWEI Argumenten; die Geschwindigkeit loest die
            // Bridge selbst aus der GNSS-Geschwindigkeit auf. Der Sim uebergab sie bisher
            // explizit und hat damit einen echten Fehler verdeckt (der Trim sah im Sim den
            // Speed, in der Firmware -1 und fiel deshalb immer aus).
            headingBridge.update(0.01f, wheelAngleFusion.getFusedAngle());
            // 10-13: EXAKT wie AutosteerProcessor.cpp:457 - der Ring wird NACH dem update
            // gefuellt (bodyHdg = frisch publiziertes psi). Ohne das ist der Ring leer und
            // jede ringbasierte Logik (B-Kette, updatePathFromRing) kann nie feuern.
            positionHistoryService((uint32_t)g_simNowMs, wheelAngleFusion.getFusedAngle(),
                                   (float)wheelAngleFusion.getAngleQuality());
        if (s_out && ((tick % 10) == 0)) {                      // virtuelle HR-Zeile je Satz
            std::fputc('>', s_out);
            // WICHTIG (10-11): die Firmware schreibt in `wheel_deg` den WERT, den sie BENUTZT
            // (AutosteerProcessor: selectSteerAngle() -> getFusedAngle()), NICHT den rohen
            // Encoderwert. Der Sim schrieb hier den ROHEN Replaywert - dieselbe Spalte
            // bedeutete damit in Sim und Feld etwas anderes, und eine Klassifikation darauf
            // war falsch (am 10-11 nachgewiesen: "Gerade" <= 2 Grad, waehrend der benutzte
            // Winkel 25 Grad war). Jetzt identisch zur Firmware.
            hrWriteSimLine(s_out, (uint32_t)g_simNowMs, wheelAngleFusion.getFusedAngle(), vScen);
            std::fputc('<', s_out);
        }
        if (s_aogOn) {
            s_aog.poll();                                   // PGNs von AgIO/AOG lesen
            // MODUL-REGISTRIERUNG (2026-11-06): AgIO fuehrt ein Modul nur, wenn es den
            // Hello beantwortet (data[3]==126 && Laenge==11 -> "Steer-Modul"). Ohne diesen
            // 11-Byte-Hello reichte AgIO zwar NMEA (PAOGI) durch, aber KEINE Binaer-PGN -
            // Folge: kein Lenkwinkel in AOG, kein gruenes Autosteer.
            // Format 1:1 wie AutosteerProcessor::sendHelloReply().
            if ((tick % 100) == 0) {
                static const uint8_t helloFromSteer[11] = { 128, 129, 126, 126, 5, 0, 0, 0, 0, 0, 71 };
                s_aog.sendToPeer((const char*)helloFromSteer, sizeof(helloFromSteer));
                s_aog.sendToAogDirect((const char*)helloFromSteer, sizeof(helloFromSteer));
            }
            // --- PGN 221: Uhr + echte Warnungen (2026-11-06g) ---------------------------
            // Uhr: Default 10 s Takt, 2 s Anzeige (SIM_HWMSG_MS / SIM_HWMSG_SEC / SIM_HWMSG).
            // Warnungen: 5 s Anzeige, Salmon-Farbe, kommen aus dem Bridge-Zustand - dieselben
            // Signale, die auch das Web-UI zeigt. Abstaende und Prioritaeten stehen im
            // Katalog (aog_hwmsg.h), damit sich Meldungen nicht gegenseitig wegwerfen.
            {
                const uint32_t nowMs = (uint32_t)g_simNowMs;
                static const uint32_t s_clkEveryMs = [] {
                    const char* e = std::getenv("SIM_HWMSG_MS");
                    return (uint32_t)(e ? std::atoi(e) : 10000);
                }();
                static const uint8_t s_clkSec = [] {
                    const char* e = std::getenv("SIM_HWMSG_SEC");
                    return (uint8_t)(e ? std::atoi(e) : 2);
                }();
                static const char* s_clkMode = [] {
                    const char* e = std::getenv("SIM_HWMSG");
                    return e ? e : "clock";
                }();
                if (s_clkEveryMs > 0u) {
                    static uint32_t s_clkLast = 0u;
                    static bool     s_clkFirst = true;
                    if (s_clkFirst || ((uint32_t)(nowMs - s_clkLast) >= s_clkEveryMs)) {
                        char clk[16] = "--:--:--";
                        if (std::strcmp(s_clkMode, "sim") != 0) {
                            const std::time_t tt = std::time(nullptr);
                            const std::tm* lt = std::localtime(&tt);
                            if (lt) {
                                std::snprintf(clk, sizeof(clk), "%02d:%02d:%02d",
                                              lt->tm_hour, lt->tm_min, lt->tm_sec);
                            }
                        }
                        const double simS = (double)(g_simNowMs * 0.001);
                        char txt[64];
                        if (std::strcmp(s_clkMode, "sim") == 0) {
                            std::snprintf(txt, sizeof(txt), "Log %4.0fs", simS);
                        } else if (std::strcmp(s_clkMode, "both") == 0) {
                            std::snprintf(txt, sizeof(txt), "%s %3.0fs", clk, simS);
                        } else {
                            std::snprintf(txt, sizeof(txt), "%s", clk);
                        }
                        if (s_hwMsg.sendText(txt, s_clkSec, 1, 0, s_clkEveryMs, nowMs)) {
                            // Erst bei ERFOLG den Takt setzen: war das Label gerade von einer
                            // Warnung belegt, wird die Uhr im naechsten Frame sofort nachgeholt
                            // statt 10 s zu warten.
                            s_clkFirst = false;
                            s_clkLast  = nowMs;
                            std::printf("HWM: \"%s\" %d s\n", txt, (int)s_clkSec);
                        }
                    }
                }
                // --- echte Warnungen ---------------------------------------------------
                const HeadingBridge::Status& stw = headingBridge.getStatus();
                static uint32_t s_weakT0 = 0u;
                static uint32_t s_noCourseT0 = 0u;
                const bool weak = !stw.attitudeTrusted;
                const bool noCourse = (!stw.pathChordValid && !stw.travelWitnessValid &&
                                       (vScen > 1.0f));
                if (weak)     { if (s_weakT0 == 0u)     { s_weakT0 = nowMs; } }
                else          { s_weakT0 = 0u; }
                if (noCourse) { if (s_noCourseT0 == 0u) { s_noCourseT0 = nowMs; } }
                else          { s_noCourseT0 = 0u; }
                if (simHwEdge(AogMsgId::PosJump, stw.pathChordSpike, nowMs) &&
                    s_hwMsg.send(AogMsgId::PosJump, nowMs)) {
                    std::printf("HWM: WARNUNG PosJump\n");
                }
                if (simHwEdge(AogMsgId::Bridge,
                              (stw.state == HeadingBridge::State::BRIDGE) ||
                              (stw.state == HeadingBridge::State::COAST), nowMs)) {
                    if (s_hwMsg.send(AogMsgId::Bridge, nowMs)) { std::printf("HWM: HINWEIS Bridge\n"); }
                }
                if (simHwEdge(AogMsgId::WeakFix,
                              (s_weakT0 != 0u) && ((uint32_t)(nowMs - s_weakT0) >= 2000u), nowMs)) {
                    if (s_hwMsg.send(AogMsgId::WeakFix, nowMs)) { std::printf("HWM: WARNUNG WeakFix\n"); }
                }
                if (simHwEdge(AogMsgId::NoCourse,
                              (s_noCourseT0 != 0u) && ((uint32_t)(nowMs - s_noCourseT0) >= 2000u), nowMs)) {
                    if (s_hwMsg.send(AogMsgId::NoCourse, nowMs)) { std::printf("HWM: HINWEIS NoCourse\n"); }
                }
            }
            if ((tick % 10) == 0) {                         // 10 Hz PAOGI wie die Firmware
                const HeadingBridge::Status& st = headingBridge.getStatus();
                const GNSSProcessor::GNSSData& gd = gnssProcessor.getData();
                char pb[256];
                const int n = buildPaogi(pb, sizeof(pb), (double)(g_simNowMs * 0.001f),
                                         gd.latitude, gd.longitude, (int)gd.fixQuality,
                                         (int)gd.numSatellites, (double)gd.hdop, 0.0,
                                         (double)gd.speedKnots, (double)st.azimuthDeg,
                                         (double)st.rollDeg, 0, (double)st.yawRateDegS);
                if (n > 0) {
                    s_aog.sendToPeer(pb, n);
                    // L3-lite (2026-11-06): PGN 253 mit dem GESCHAETZTEN Knickwinkel hinterher.
                    // AOG zeichnet die Maschine damit (CVehicle.cs: modelSteerAngle = 0.5*Winkel)
                    // und rechnet die Section-Control-Ueberdeckung. Die Firmware sendet diese PGN
                    // laengst - im Sim fehlte sie, deshalb blieb die Maschine hier immer gerade.
                    {
                        // B10.97 (2026-11-08): den ANGEWANDTEN Knick senden (ratenbegrenzt,
                        // geglaettet, gamma), nicht die rohe Schaetzung - genau wie die Firmware
                        // (AutosteerProcessor.cpp: angleForAog = getAppliedArticulationDeg()).
                        // Mit der Rohschaetzung war im Replay ein Zappeln zu sehen, das die
                        // Firmware so nie nach AOG schickt.
                        const bool ok = headingBridge.hasArticulationEstimate();
                        const bool appOk = headingBridge.hasAppliedArticulation();
                        const float steerDeg = appOk ? headingBridge.getAppliedArticulationDeg() : 0.0f;
                        const int16_t steer = (int16_t)(steerDeg * 100.0f);
                        // AOG-Konventionen (UDPComm.Designer.cs, case 253):
                        //   heading 9999 = NICHT benutzen (sonst setzt AOG imuHeading!)
                        //   roll    8888 = NICHT benutzen
                        //   data[11] bit0 = workSwitchHigh, bit1 = steerSwitchHigh
                        uint8_t p253[14] = { 0x80, 0x81, 0x7E, 0xFD, 0x08,
                                             (uint8_t)(steer & 0xFF), (uint8_t)((steer >> 8) & 0xFF),
                                             0x0F, 0x27,   // heading = 9999  -> AOG laesst seinen Wert
                                             0xB8, 0x22,   // roll    = 8888  -> AOG laesst seinen Wert
                                             0x03,         // work+steer switch high (kein Motor, aber "bereit")
                                             0x00,         // pwm display
                                             0x00 };       // checksum
                        uint8_t ck = 0;
                        for (int k = 2; k < 13; k++) { ck += p253[k]; }
                        p253[13] = ck;
                        s_aog.sendToPeer((const char*)p253, sizeof(p253));
                        s_aog.sendToAogDirect((const char*)p253, sizeof(p253));   // an AgIO vorbei
                        // SIM-DEBUG: was geht als Lenkwinkel raus?
                        static unsigned s_253dbg = 0;
                        if ((++s_253dbg % 10) == 0) {
                            std::printf("PGN253: ok=%d gam=%.1f app=%.1f steer=%d (%.2f Grad)\n",
                                        ok ? 1 : 0, (double)headingBridge.getArticulationEstimateDeg(),
                                        (double)headingBridge.getAppliedArticulationDeg(),
                                        (int)steer, (double)steer * 0.01);
                        }
                    }
                    if (s_aog.txCount <= 4) { std::printf("TX: %s", pb); }   // erste Saetze mitschreiben
                    static unsigned s_sent = 0;                              // Satz-Takt messen
                    static double   s_sentT0 = wallNowS();
                    if ((++s_sent % 100) == 0) {
                        const double w = wallNowS() - s_sentT0;
                        std::printf("TX-RATE: %u PAOGI-Saetze in %.1f s Wanduhr -> %.2f Hz (Soll 10.00)\n",
                                    s_sent, w, (w > 0.01) ? (double)s_sent / w : 0.0);
                    }
                }
            }
        }
        if (((tick % 10) == 0) && s_stop.tick(wallNowS())) { break; }   // 10 Hz: Stop-Wege pruefen
        // --- A10-Diagnose (10-11): WOHER kommt der grosse Schritt auf der Geraden? ------
        // Sim-only. Ringpuffer ueber 6 Frames; sobald ein Schritt >= 1,5 Grad auftritt,
        // waehrend |Lenkwinkel| <= 2 Grad ist, wird die Historie ausgedruckt (max. 8-mal).
        // Damit wird die Quelle GEMESSEN statt geraten: man sieht, ob der Schritt aus dem
        // Zustand (smooth), aus dem Vorhalt (azOut - smooth), aus der Begrenzung (clip)
        // oder aus einem Snap kommt.
        {
            static double hAz[6], hSm[6], hAl[6], hLe[6];
            static unsigned long hTick[6];
            static float hClip[6], hSnap[6], hLim[6];
            static int hIdx = 0, hCount = 0, hTrig = 0, hAtQ[6], hGate[6];
            static float prevAz = 0.0f;
            static bool prevOk = false;
            const HeadingBridge::Status& st = headingBridge.getStatus();
            float dAz = 0.0f;
            if (prevOk) {
                float dd = st.azimuthDeg - prevAz;
                while (dd > 180.0f) dd -= 360.0f;
                while (dd < -180.0f) dd += 360.0f;
                dAz = dd;
            }
            hTick[hIdx] = (unsigned long)tick;
            hAz[hIdx] = (double)st.azimuthDeg;
            hSm[hIdx] = (double)st.outSmoothDeg;
            hAl[hIdx] = (double)st.outFenceAllowedDegS;
            hLe[hIdx] = (double)(st.azimuthDeg - st.outSmoothDeg);
            hClip[hIdx] = (float)st.outFenceClip;
            hSnap[hIdx] = (float)st.outSnapSrc;
            hLim[hIdx] = (float)st.outLimClip;
            hAtQ[hIdx] = (int)st.attQualGood;
            hGate[hIdx] = st.modelGateActive ? 1 : 0;
            hIdx = (hIdx + 1) % 6;
            if (hCount < 6) hCount++;
            if (prevOk && fabsf(dAz) >= 1.5f && hTrig < 8 && hCount >= 6) {
                hTrig++;
                std::printf("A10-TRIG #%d  t=%.2fs  Schritt %+.2f Grad  Lenkw=%.2f  v=%.2f  attQ=%d gate=%d  "
                            "cliprate=%.2f  snap=%d\n",
                            hTrig, (double)(g_simNowMs * 0.001f), (double)dAz,
                            (double)wheelScen, (double)vScen, (int)st.attQualGood,
                            st.modelGateActive ? 1 : 0, (double)st.outFenceAllowedDegS,
                            (int)st.outSnapSrc);
                std::printf("   tick   azOut     smooth     lead    clip  allowed  snap lim  attQ gate\n");
                for (int q = 0; q < 6; q++) {
                    const int k2 = (hIdx + q) % 6;   // aeltester zuerst
                    std::printf("   %5lu %8.3f %9.3f %8.3f %6.0f %8.2f %5.0f %3.0f %4d %4d\n",
                                hTick[k2], hAz[k2], hSm[k2], hLe[k2], (double)hClip[k2],
                                hAl[k2], (double)hSnap[k2], (double)hLim[k2], hAtQ[k2], hGate[k2]);
                }
            }
            prevAz = st.azimuthDeg;
            prevOk = true;
        }
        if (s_rt) {                                         // Takt gegen die Sollzeit stellen
            const double want  = (double)((int32_t)(g_simNowMs - s_t0Ms)) * 0.001;
            const double slack = (s_wall0 + want) - wallNowS();
            if (slack > 0.0005) { Sleep((DWORD)(slack * 1000.0)); }
        }
        if (s_replay && (s_idx >= s_recs.size()) && ((tick % 10) == 0)) break;   // Replay zu Ende
        if ((tick % 100) == 0) {
            const HeadingBridge::Status& s = headingBridge.getStatus();
            // 2026-11-06: Knickwinkel-Schaetzung + ihre Unsicherheit (Beleg fuer die Schranke:
            // allowed = v*sin((|gamma| + k*sigma)/2)/(L/2) + margin).
            std::printf("    ART: gamma=%6.2f  sigma=%5.2f  valid=%d  k=%4.1f -> |w|=%6.2f  fence=%7.1f deg/s\n",
                        (double)headingBridge.getArticulationEstimateDeg(),
                        (double)headingBridge.getArticulationSigmaDeg(),
                        headingBridge.hasArticulationEstimate() ? 1 : 0,
                        (double)headingBridge.getConfig().artEstSigmaScale,
                        (double)(fabsf(headingBridge.getArticulationEstimateDeg()) +
                                 headingBridge.getConfig().artEstSigmaScale *
                                 headingBridge.getArticulationSigmaDeg()),
                        (double)s.outFenceAllowedDegS);
            std::printf("t=%6.2fs  az=%7.2f  roll=%6.2f  sigma=%5.2f  src=%d state=%d att=%d rej=%d seen=%u rejn=%u  | BL: suggest=%u/%.3fm suspect=%d ref=%.3f  | A10: nz=%.2f a=%.2f  | V: raw=%.2f pos=%.2f fus=%.2f win=%.2fs/%.2fm ratio=%.2f doubt=%u\n",
                        (double)(g_simNowMs * 0.001f), (double)s.azimuthDeg,
                        (double)s.rollDeg, (double)s.sigmaDeg,
                        (int)s.source, (int)s.state, (int)s.attitudeTrusted, (int)s.lastReject, (unsigned)s.framesSeen, (unsigned)s.framesRejected,
                        (unsigned)s.baselineSuggestCount, (double)s.baselineSuggestionM,
                        (int)s.baselineRefSuspect, (double)s.baselineRefM,
                        (double)s.outNoiseDeg, (double)s.outAlphaUsed,
                        (double)lastRawSpeedMpsSim, (double)s.speedPosMps, (double)s.speedFusedMps,
                        (double)s.speedWinDtS, (double)s.speedWinDistM, (double)s.speedRatio,
                        (unsigned)s.speedDoubt);
        }
    }
    if (s_rt) {
        timeEndPeriod(1);
        const double wall = wallNowS() - s_wall0;
        const double logS = s_recs.empty() ? wall
                          : (double)((int32_t)(s_recs.back().tMs - s_t0Ms)) * 0.001;
        std::printf("ECHTZEIT-PRUEFUNG: Log %.1f s in %.1f s Wanduhr -> Faktor %.3f (1.000 = echtzeit)\n",
                    logS, wall, (logS > 0.01) ? (wall / logS) : 0.0);
    }
    if (s_stop.wasRequested()) {
        std::printf("STOPP: %s (nach %.1f s Logzeit)\n", s_stop.reason,
                    (double)((int32_t)(g_simNowMs - s_t0Ms)) * 0.001);
    }
    s_stop.end();
    if (s_aogOn) { s_aog.end(); std::printf("AOG-UDP: rx=%u tx=%u\n", s_aog.rxCount, s_aog.txCount); }
    if (s_out) { std::fclose(s_out); std::printf("VIRT-LOG geschrieben: %s\n",
        s_replay ? ((argc > 2) ? argv[2] : "(?") : (hrOutEnv ? hrOutEnv : "(?")); }
    std::printf("FERTIG\n");
    return 0;
}
