# ELMS COMMAND Verification Report (`emergency_app/`)

**Static Analysis:** `flutter analyze --no-pub` → **0 issues found!**  
**Automated Tests:** `10 / 10 passed` (`9` tests in `widget_test.dart` + `1` pixel capture test in `screenshot_capture_test.dart`)  
**Universal Debug APK:** `emergency_app/build/app/outputs/flutter-apk/app-debug.apk` (`176,857,635` bytes, SHA-256 `101280CC256B8E495E118213423ADDE0DE4D4B6262EB821ECB747E8517C4D81D`)

## Verified Components & Flows
1. **Readiness Hub (`readiness_hub_screen.dart`)**: Honest backend, DB, WebSocket, GPS permission/accuracy, and notification readiness indicators.
2. **ID-First Unit Verification (`emergency_controller.dart`)**: Automatically looks up enrolled unit authorization and agency/dispatch type via `/api/admin/emergency-vehicles` and reflects revocation status in `MissionActivationScreen`.
3. **Destination & Facility Discovery (`facility_repository.dart`, `mission_activation_screen.dart`)**:
   - Bundled `assets/facilities_in.json` works completely offline (Hospitals, Fire Stations, Police Stations sorted by distance, labeled *"Cached coordinates only; bed capacity and live ED status are not verified"*).
   - Search queries offline cache + OpenStreetMap Nominatim (`ELMS-Emergency-Command/2.1`), supports favorites/recent destinations, and long-press map pin destination selection in `EmergencyMap`.
4. **Live Operations, Reroute & History (`emergency_dashboard_screen.dart`, `mission_history_screen.dart`, `mission_report_screen.dart`)**: Route deviation check (`> 35m` triggers `/api/emergency/reroute-check`), `< 80m` arrival notice, filterable mission history, and anonymized JSON report copy.
5. **Deterministic Voice Assistant (`voice_assistant_service.dart`)**: EN/TE/TA command parsing (`start mission`, `stop mission`, `find nearby hospitals`, `distance/ETA`, `connection status`, `summary`) with mandatory confirmation dialogs for starting/stopping missions.
6. **Rendered Captures (Flutter `flutter_test` Skia Ahem font)**: `cmd_home_day.png`, `cmd_activation.png`, `cmd_readiness.png`, `cmd_report.png`, `cmd_home_lowlight.png` verified in `audit_reports/evidence/live_screenshots/`.

**Remaining Blockers:** Real Android device GPS movement trial, physical speaker voice test, live FCM (`google-services.json`), and signed release APK (`key.properties`).
