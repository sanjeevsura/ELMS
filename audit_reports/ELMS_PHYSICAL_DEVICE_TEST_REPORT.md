# ELMS Physical Device Verification Report

**Status:** **BLOCKED** (Physical Android hardware and Firebase/signing credentials are unavailable in this workstation environment.)

## Verification Scope & Honest Classification
- **What IS Verified**:
  - Backend FastAPI + MongoDB 9.0 E2E pipeline (`master_live_verifier.py`), all unit/integration/UI widget tests (`27` pytest + `10` emergency_app + `8` driver_app), universal debug APKs built cleanly, headless Chrome/Edge browser renders (`control_desktop.png`, `control_mobile.png`, `web_mobile.png`), and Flutter Skia `flutter_test` layout captures (rendered with Flutter's test Ahem font).
- **What Remains BLOCKED (`L4`)**:
  1. Two physical Android smartphones executing a supervised closed-course stationary/slow-speed test (`Device A: ELMS COMMAND`, `Device B: ELMS DRIVE`).
  2. Real Android `FusedLocationProvider` GPS accuracy/drift & background foreground-service survival across OEM battery savers.
  3. Live Firebase Cloud Messaging token registration and background wake delivery when `driver_app` is backgrounded/minimized.
  4. Native Android hardware speaker Telugu (`te-IN`) & Tamil (`ta-IN`) TTS pronunciation quality and physical `Vibration` pattern check.

## Supervised Closed-Course Pre-Check Procedure (Ready for User Execution)
1. Provision `backend/firebase-service-account.json` & both `google-services.json` files outside Git.
2. Deploy `backend/` over TLS (`deploy/nginx.conf`) or local Wi-Fi test server (`AUTH_REQUIRED=true`, `SAFETY_STRICT_NON_DIRECTIONAL=true`).
3. Install `ELMS_COMMAND` on Device A & `ELMS_DRIVE` on Device B; test stationary & walking speed ahead/behind/parallel/consent-withdrawal flows in an empty lot or supervised closed track.
