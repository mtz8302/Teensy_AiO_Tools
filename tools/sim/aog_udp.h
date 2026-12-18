#pragma once
// ---------------------------------------------------------------------------
// tools/sim/aog_udp.h - S2b: die virtuelle Fahrt fuer AgOpenGPS sichtbar machen.
// Ports/Verhalten 1:1 wie die Firmware:
//   * EMPFANGEN auf 8888  (AgIO/AOG -> Modul; QNEthernetUDPHandler.cpp:111)
//   * SENDEN  an <AOG>:9999 (QNEthernetUDPHandler.cpp:299, ConfigManager.cpp:510)
// Die Ziel-IP wird aus dem letzten empfangenen Datagramm GELERNT (AOG sendet
// PGNs an 8888); Fallback-IP optional per Argument (z. B. 192.168.5.126).
// Gesendet wird $PAOGI (Feldreihenfolge 1:1 wie NAVProcessor.cpp:338-371),
// Heading = status.azimuthDeg, Roll = status.rollDeg - genau wie exposeToAog.
// ---------------------------------------------------------------------------
#include <winsock2.h>
#include <ws2tcpip.h>
#include <cstdio>
#include <cstdint>
#include <cstdlib>

struct AogUdp {
    SOCKET s = INVALID_SOCKET;
    sockaddr_in peer{}; bool havePeer = false;
    uint16_t listenPort = 8888, sendPort = 9999;
    unsigned rxCount = 0, txCount = 0, txFail = 0;
    bool alsoLoopback = true;      // zusaetzlich IMMER an 127.0.0.1:9999 (AgIO lauscht auf 0.0.0.0)
    bool listening = false;        // true, wenn 8888 wirklich gebunden wurde

    // --- Direkt an AOG (2026-11-06) ------------------------------------------------------
    // AgIO (lauscht auf 9999) reicht PAOGI an AOG weiter, die Binaer-PGN 253 aber nicht -
    // AOG bekam deshalb keinen Lenkwinkel. AgIO selbst liefert an epAgOpen = 127.0.0.1:15555
    // (UDP.designer.cs), also schicken wir die 253 zusaetzlich auf genau diesem Weg.
    // Abschaltbar mit SIM_AOG_DIRECT=0; Ziel ueber SIM_AOG_IP / SIM_AOG_PORT.
    SOCKET      sAog = INVALID_SOCKET;
    sockaddr_in aogPeer{};
    bool        aogDirect = false;

    void beginAogDirect(const char* ip, unsigned port) {
        sAog = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (sAog == INVALID_SOCKET) { std::printf("AOG-DIRECT: socket fehlgeschlagen\n"); return; }
        aogPeer.sin_family = AF_INET;
        aogPeer.sin_port   = htons((u_short)port);
        inet_pton(AF_INET, ip, &aogPeer.sin_addr);
        aogDirect = true;
        std::printf("AOG-DIRECT: sende zusaetzlich direkt an AOG %s:%u\n", ip, port);
    }

    void sendToAogDirect(const char* d, int len) {
        if (!aogDirect || (sAog == INVALID_SOCKET)) { return; }
        if (sendto(sAog, d, len, 0, (sockaddr*)&aogPeer, sizeof(aogPeer)) > 0) { txCount++; }
    }

    void sendToPeer(const char* text, int len) {
        sockaddr_in t = peer; t.sin_port = htons(sendPort);
        if (sendto(s, text, len, 0, (sockaddr*)&t, sizeof(t)) > 0) { txCount++; }
        else {
            txFail++;
            if (txFail <= 3) {
                char ip[32]{}; inet_ntop(AF_INET, &t.sin_addr, ip, sizeof(ip));
                std::printf("AOG-UDP: sendto %s:%u FEHLER (%d)\n", ip, sendPort, WSAGetLastError());
            }
        }
        if (alsoLoopback) {
            sockaddr_in l{}; l.sin_family = AF_INET; l.sin_port = htons(sendPort);
            inet_pton(AF_INET, "127.0.0.1", &l.sin_addr);
            if (sendto(s, text, len, 0, (sockaddr*)&l, sizeof(l)) > 0) { txCount++; } else { txFail++; }
        }
    }

    bool begin(const char* fallbackIp = "127.0.0.1") {
        WSADATA w; if (WSAStartup(MAKEWORD(2, 2), &w) != 0) return false;
        s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        if (s == INVALID_SOCKET) return false;
        BOOL yes = TRUE; setsockopt(s, SOL_SOCKET, SO_REUSEADDR, (const char*)&yes, sizeof(yes));
        // 8888 NUR binden, wenn ausdruecklich gewuenscht (SIM_LISTEN8888=1).
        // Grund (gemessen 10-11): in AgOpenGPS v6 laeuft der Link AgIO <-> AOG
        // selbst ueber UDP 8888 auf dem Loopback - ein Bind hier nimmt AOG den
        // GPS-Eingang. Fuer den reinen GPS-Feed brauchen wir kein 8888.
        if (std::getenv("SIM_LISTEN8888") == nullptr) {
            std::printf("AOG-UDP: kein 8888-Bind (AgIO<->AOG-Link bleibt frei)\n");
        } else {
            sockaddr_in a{}; a.sin_family = AF_INET; a.sin_addr.s_addr = htonl(INADDR_ANY);
            a.sin_port = htons(listenPort);
            if (bind(s, (sockaddr*)&a, sizeof(a)) != 0) {
                std::printf("AOG-UDP: bind auf %u fehlgeschlagen (err=%d)\n", listenPort, WSAGetLastError());
            } else { listening = true; }
        }
        u_long nb = 1; ioctlsocket(s, FIONBIO, &nb);
        // SIM_BIND_IP (2026-11-06): Quelle auf die LAN-Adresse binden. AgIO verwirft Pakete,
        // die nicht aus dem eingestellten Subnetz kommen - der Sim sendete bisher von
        // 127.0.0.1, und damit kamen PAOGI/PGN253 in AgIO gar nicht an (Symptom: AOG zeigt
        // keinen Lenkwinkel, obwohl der Sim sendet). Beispiel: SIM_BIND_IP=192.168.5.13
        if (const char* b = std::getenv("SIM_BIND_IP")) {
            sockaddr_in a{}; a.sin_family = AF_INET; a.sin_port = 0;   // Port 0 = beliebig
            if (inet_pton(AF_INET, b, &a.sin_addr) == 1 &&
                bind(s, (sockaddr*)&a, sizeof(a)) == 0) {
                std::printf("AOG-UDP: Quelle gebunden an %s\n", b);
            } else {
                std::printf("AOG-UDP: bind an %s fehlgeschlagen (err=%d)\n", b, WSAGetLastError());
            }
        }
        peer.sin_family = AF_INET; peer.sin_port = htons(sendPort);
        inet_pton(AF_INET, fallbackIp, &peer.sin_addr);
        std::printf("AOG-UDP: %s -> sende an %s:%u (Ziel wird gelernt)\n",
                    listening ? "hoere auf 8888" : "nur senden, kein lokaler Port",
                    fallbackIp, sendPort);
        // Direkt an AOG (siehe sendToAogDirect): an AgIO vorbei, weil AgIO die 253 nicht
        // weiterreicht. Default AN, mit SIM_AOG_DIRECT=0 abschaltbar.
        {
            const char* off = std::getenv("SIM_AOG_DIRECT");
            if (!(off && (off[0] == '0'))) {
                const char* aip  = std::getenv("SIM_AOG_IP");
                const char* aport = std::getenv("SIM_AOG_PORT");
                beginAogDirect(aip ? aip : "127.0.0.1",
                               aport ? (unsigned)std::atoi(aport) : 15555u);
            }
        }
        return true;
    }

    void poll() {                       // nicht blockierend; lernt die Gegenstelle
        if (!listening) { return; }
        char b[1024];
        for (int k = 0; k < 8; ++k) {
            sockaddr_in from{}; int fl = sizeof(from);
            const int n = recvfrom(s, b, sizeof(b), 0, (sockaddr*)&from, &fl);
            if (n <= 0) { break; }
            rxCount++;
            if (!havePeer && (n >= 5)) {
                peer = from; havePeer = true;
                char ip[32]{}; inet_ntop(AF_INET, &from.sin_addr, ip, sizeof(ip));
                std::printf("AOG-UDP: Gegenstelle gelernt: %s:%u\n", ip, ntohs(from.sin_port));
            }
        }
    }

    // sendToPeer steht OBEN (mit Loopback-Versand + Fehlerausgabe).

    void end() { if (s != INVALID_SOCKET) { closesocket(s); s = INVALID_SOCKET; } WSACleanup(); }
};

// $PAOGI,time,lat,NS,lon,EW,fixQ,sats,hdop,alt,ageDGPS,speedKn,heading,roll,pitch,yawRate*cs
inline int buildPaogi(char* out, int cap, double tSec, double latDeg, double lonDeg, int fixQ,
                      int sats, double hdop, double altM, double speedKnots,
                      double headingDeg, double rollDeg, int pitchInt, double yawRateDegS) {
    const double alat = (latDeg < 0 ? -latDeg : latDeg); const char ns = (latDeg < 0 ? 'S' : 'N');
    const double alon = (lonDeg < 0 ? -lonDeg : lonDeg); const char ew = (lonDeg < 0 ? 'W' : 'E');
    const int dLat = (int)alat; const double mLat = (alat - dLat) * 60.0;
    const int dLon = (int)alon; const double mLon = (alon - dLon) * 60.0;
    char body[256];
    const int n = std::snprintf(body, sizeof(body),
        "$PAOGI,%.1f,%02d%08.5f,%c,%03d%08.5f,%c,%d,%d,%.1f,%.3f,%.1f,%.3f,%.1f,%.2f,%d,%.2f",
        tSec, dLat, mLat, ns, dLon, mLon, ew, fixQ, sats, hdop, altM, 0.0,
        speedKnots, headingDeg, rollDeg, pitchInt, yawRateDegS);
    if ((n <= 0) || (n >= (int)sizeof(body))) { return 0; }
    unsigned cs = 0;
    for (int i = 1; i < n; ++i) { cs ^= (unsigned char)body[i]; }
    return std::snprintf(out, cap, "%s*%02X\r\n", body, cs & 0xFFu);
}
