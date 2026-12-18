#pragma once
// ---------------------------------------------------------------------------
// tools/sim/hr_writer.h - schreibt eine virtuelle HR-Zeile im ORIGINAL-FORMAT
// (identisch zu HeadingBridge.cpp:3926-3932, 101 Spalten) -> das resultierende
// *.virt.txt ist ein DROP-IN fuer alle bestehenden Analyse-Werkzeuge.
// Aufruf je GNSS-Satz (nicht je Tick!): hrWriteSimLine(f, now, wheelDeg, speedMps).
// Felder, die der Sim nicht kennt (Regler-Zaehler, Ring-Felder), werden mit
// neutralen Werten geschrieben - sie sind im Sim nicht aussagekraeftig.
// ---------------------------------------------------------------------------
#include <cstdio>
#include <cstdint>
#include "src/HeadingBridge.h"
#include "WheelAngleFusion.h"   // 10-11: der VWAS ist die zweite echte Quelle im Sim
#include "gnss_stub.h"

// Der VWAS wird in main.cpp angelegt (ein Objekt je Prozess).
extern WheelAngleFusion wheelAngleFusion;

inline void hrWriteSimLine(FILE* f, uint32_t now, float wheelDeg, float speedMps) {
    const GNSSProcessor::GNSSData& d = gnssProcessor.getData();
    const HeadingBridge::Status& s = headingBridge.getStatus();
    const WheelAngleFusion::ZeroObserverStatus zo = wheelAngleFusion.getZeroObserverStatus();
    const HeadingBridge::LogExtra ex = headingBridge.logExtra();   // B10.54: gleiche Spalten wie die Firmware

    std::fprintf(f,
        "HR,%lu,%.7f,%.7f,%.3f,%.2f,%.2f,%.2f,%u,%u,%u,%.2f,%.2f,%.2f,"
        "%+.2f,%s,%s,%.2f,%.3f,%.2f,%.3f,%.2f,%+.1f,%.2f,%+.2f,%.3f,"
        "%+.1f,%s,%lu,%lu,%.3f,%lu,%lu,%lu,%lu,%.4f,%lu,%u,%u,%.1f,%.2f,%.2f,%u,%.1f,%+.1f,%+.2f,%+.1f,%+.1f,%.1f,%.1f,%+.1f,%d,%u,%+.2f,%.2f,%u,%.1f,%d,%.2f,"
        "%+.1f,%+.2f,%.3f,%u,%.1f,%.2f,%.2f,%u,%u,%u,"
        "%+.1f,%u,%lu,%u,%.1f,%+.1f,%u,%u,%u,%+.1f,%u,%u,"
        "%u,%u,"
        "%.2f,%u,%.2f,%.2f,%.3f,%.2f,%.2f,%.2f,%.2f,%d,%u,%.2f,%.2f,%.2f,%u,%.2f,%.7f,%.7f,%.3f,"
        // --- 102...114 (2026-10-11): VWAS-Beobachter ---------------------------
        // Der Simulator enthaelt (noch) KEINEN WheelAngleFusion -> alle VWAS-Werte
        // sind 0. Reihenfolge/Typen exakt wie in HeadingBridge.cpp:3951ff, damit
        // der virtuelle Log weiter ein DROP-IN fuer die Werkzeuge ist. Sobald der
        // VWAS im Sim laeuft, werden hier enc_cnt/enc_deg/enc_off/zo_res/zo_st/
        // zo_fit/zo_gain/zo_roll/zo_rate/gps_a/aog_zero/aog_wasoff/cpd_aog
        // durchgereicht (dann auch aog_wasoff/cpd_aog aus den NMEA-Inputs).
        "%ld,%.2f,%.2f,%.2f,%u,%u,%.3f,%.2f,%.2f,%.2f,%u,%.2f,%.2f,%.2f,%.1f,%u,%.1f,%u,%.2f",
        (unsigned long)now,
        d.latitude, d.longitude,
        (double)speedMps, (double)d.headingTrue,
        (double)d.dualHeading, (double)d.dualRoll,
        (unsigned)d.headingQuality, (unsigned)d.numSatellites, (unsigned)d.fixQuality,
        (double)wheelDeg,
        (double)s.vehicleHeadingDeg, (double)s.sigmaDeg, (double)s.steerBiasDeg,
        HeadingBridge::sourceName(s.source), HeadingBridge::stateName(s.state),
        (double)s.pathLastDeg,
        (double)s.projCtkM, (double)s.projDistM, (double)s.projAlongM, (double)s.projRdeg,
        (double)s.mountOffsetMeasuredDeg, (double)s.steerScaleEstimate, 0.0 /*sideSlip*/,
        (double)s.baselineLengthM, (double)s.baselineDevPct,
        HeadingBridge::reasonName(s.lastReject), (unsigned long)s.posFaults,
        (unsigned long)s.gapThresholdMs, 1.0 /*vScale*/,
        (unsigned long)s.projUpdates,
        (unsigned long)gnssProcessor.getPositionCount(),
        (unsigned long)gnssProcessor.getPositionAgeMs(),
        (unsigned long)s.steerScaleLearnSamples,
        (double)s.steerScaleSpread, 0UL /*vScaleSamples*/,
        (unsigned)s.reverseDirection, (unsigned)s.dirChanging,
        (double)s.dirDevDeg, (double)s.dirRefDistM, (double)s.dirSigmaM,
        (unsigned)s.posFallbackActive, (double)s.posFallbackM,
        (double)s.imuRateDegS, (double)s.imuYawBiasDegS,
        (double)s.imuHeadingDeg, (double)s.imuHdgOffsetDeg,
        (double)s.rollDeg, (double)s.azimuthDeg,
        (double)s.aogTargetDeg, (int)s.pwmOut, (unsigned)(s.guidanceActive ? 1 : 0),
        (double)s.steerOffsetEstimateDeg, (double)s.modelDevDeg,
        (unsigned)(s.modelGateActive ? 1 : 0), (double)s.yawRateDegS,
        (int)s.wheelAngleQuality, (double)d.hdop,
        // --- 59...68 exakt nach HeadingBridge.cpp:4018-4022 -------------------
        (double)s.psiAttDevDeg, (double)s.lastInnovDeg, (double)s.lastGainK,
        (unsigned)s.lastMeasKind, (double)s.dirTravelDeg, (double)s.posStepRawM,
        (double)s.posStepPubM, (unsigned)(s.posLimited ? 1 : 0),
        (unsigned long)s.headingReseeds, (unsigned)s.dirVetoes,
        // --- 69...80 exakt nach 4023-4046 ------------------------------------
        // psi_imu braucht das private psi, out_res das lokale outResidDeg ->
        // im Sim 0 (im HR_HDR dokumentiert). nav/gps_flags sind aus den
        // Stub-Flags EXAKT nachgebildet.
        0.0 /*psi - imuHeadingDeg*/, (unsigned)s.imuFlags,
        (unsigned long)s.imuHeadingAgeMs, (unsigned)imuProcessor.getCurrentData().quality,
        (double)imuProcessor.getCurrentData().heading, (double)s.imuRollDeg,
        (unsigned)s.vwasHeadingSource, (unsigned)s.rollSource, 0U /*cogValid*/,
        (double)(s.travelWitnessValid ? s.travelWitnessDeg : -1.0f),
        (unsigned)((d.hasDualHeading || d.hasINS) ? 2 : (gnssProcessor.hasGPS() ? 1 : 0)),
        (unsigned)((d.hasDualHeading ? 1 : 0) | (d.hasINS ? 2 : 0) |
                   (gnssProcessor.hasGPS() ? 4 : 0) | (gnssProcessor.hasFix() ? 8 : 0)),
        // --- 81...82 (4047-4049) --------------------------------------------
        (unsigned)(s.rollSuspect ? 1 : 0), (unsigned)(s.yawRateZeroed ? 1 : 0),
        // --- 83...91 (4050-4064) --------------------------------------------
        (double)s.rateLimitAllowedDegS, (unsigned)s.rateLimitClipped,
        (double)s.rateLimitPathDegS, (double)s.lastMeasRDeg,
        (double)d.uniLengthM, (double)d.uniHeadingDeg, (double)d.uniPitchDeg,
        (double)d.uniHdgStdDevDeg, (double)d.uniPtchStdDevDeg,
        // --- 92...98 (4065-4077) --------------------------------------------
        (int)s.attQualGood, (unsigned)s.outSnapSrc, (double)s.outSmoothDeg,
        0.0 /*outResidDeg*/, (double)s.outResidLimDegS,
        (unsigned)(s.psiNetClip ? 1 : 0), (double)s.modelSuppressedDegS,
        // --- 99...101 (4078-4079) -------------------------------------------
        (double)d.latitude, (double)d.longitude, (double)s.nmeaDiffM,
        // --- 102...114: VWAS-Beobachter (10-11) - ECHTE Werte aus dem VWAS ----
        // Seit 10-11 laeuft WheelAngleFusion im Sim, also sind diese Spalten keine
        // Platzhalter mehr: enc_cnt/enc_deg/enc_off = Ein- und Ausgang, zo_res =
        // der Trim (der aktuelle Lenkwinkelfehler), gps_a = die eigene Kruemmung.
        // aog_zero/aog_wasoff/cpd_aog: AOG-Werte; im Sim 0 (kein PGN 252).
        (long)wheelAngleFusion.getRawCounts(), (double)wheelAngleFusion.getEncoderAngle(),
        (double)wheelAngleFusion.getEncoderOffset(), (double)zo.residualDeg,
        (unsigned)zo.state, (unsigned)zo.fits, (double)zo.gainDegPerDeg,
        (double)zo.rollMeanDeg, (double)zo.acquireRateDegPerSec,
        (double)wheelAngleFusion.getGPSAngle(), 0u /*aog_zero*/,
        (double)wheelAngleFusion.getAogWasOffset(), (double)wheelAngleFusion.getAogCountsPerDegree(),
        (double)s.vwasTrimAppliedDeg,
        // --- 116...118 (2026-10-13): B-Kette (path_chord/pc_ok/pc_lag) ----------
        (double)s.pathChordDeg, (unsigned)(s.pathChordValid ? 1 : 0),
        // --- 119 (2026-10-13, B10.40): die WIRKLICH benutzte Sehnenlaenge in Metern.
        // pc_step/pc_len-Zusatz und v_pos/v_ratio wurden 10-14 wieder ENTFERNT (aus
        // lat/lon/t_ms/v_mps exakt nachrechenbar) - 120 Spalten, abwaertskompatibel.
        (double)s.pathChordLagDeg, (unsigned)s.azSrc,
        (double)s.pathChordLenM);
    // --- 121...126 (B10.52/B10.54): Diagnose, exakt wie HeadingBridge::logRawFrame -------
    // Zweiter fprintf statt den langen Formatstring umzubauen (gleiche Bauform wie in der
    // Firmware: vier/fuenf Haeppchen, kein einzelner Riesenaufruf).
    std::fprintf(f, ",%u,%.2f,%.2f,%.2f,%u,%.2f,%.2f\r\n",
                 (unsigned)ex.pcRej, (double)ex.pcDev, (double)ex.antLead,
                 (double)ex.artHalf, (unsigned)ex.vehType, (double)ex.yrRaw,
                 (double)ex.crResid);
}
