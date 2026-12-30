# ELMS Release APK Deliverables & Build Report

## Built Artifacts (Universal APKs Verified)

| App | Variant | Artifact Path | File Size (Bytes) | SHA-256 Checksum | Build Status | Signing Status |
|---|---|---|---|---|---|---|
| `ELMS COMMAND` (`emergency_app`) | Universal Debug | `emergency_app/build/app/outputs/flutter-apk/app-debug.apk` | `176,857,635` | `101280CC256B8E495E118213423ADDE0DE4D4B6262EB821ECB747E8517C4D81D` | **PASS** | Debug keystore (dev only) |
| `ELMS DRIVE` (`driver_app`) | Universal Debug | `driver_app/build/app/outputs/flutter-apk/app-debug.apk` | `186,715,977` | `E2D34C614831899D5FCB93EB4F3D99C1A8FBCB62041D91D1E8CF7222F7A5AF27` | **PASS** | Debug keystore (dev only) |
| `ELMS_COMMAND_RELEASE.apk` | Signed Release | *(not built)* | — | — | **BLOCKED** | `emergency_app/android/key.properties` missing |
| `ELMS_DRIVE_RELEASE.apk` | Signed Release | *(not built)* | — | — | **BLOCKED** | `driver_app/android/key.properties` missing |

## Required User Setup for Signed Release APKs
1. Generate a release keystore (`keytool -genkey -v ... -keystore elms-release.jks`).
2. Create `emergency_app/android/key.properties` and `driver_app/android/key.properties` (excluded in `.gitignore`) with `storePassword`, `keyPassword`, `keyAlias`, `storeFile`.
3. Place matching `google-services.json` files under `emergency_app/android/app/` and `driver_app/android/app/`.
4. Run `flutter build apk --release --no-pub` sequentially for each app and rename the resulting universal APKs cleanly.
