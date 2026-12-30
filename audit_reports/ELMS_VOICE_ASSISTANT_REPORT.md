# ELMS Voice Assistant & Multilingual Intelligence Report

**Languages Supported:** English (`en-US`), Telugu (`te-IN`), Tamil (`ta-IN`)  
**Components:** `emergency_app/lib/services/voice_assistant_service.dart`, `driver_app/lib/services/audio_haptic_service.dart`, `driver_app/lib/widgets/elms_components.dart`

## Design & Safety Guarantees
- **Deterministic Command Execution**: Both mobile voice assistants parse commands deterministically (zero runtime generative AI / LLM involvement in safety instructions, corridor activation, or route guidance).
- **Mandatory Consequential Confirmation**: Inside ELMS COMMAND (`emergency_dashboard_screen.dart`), `start mission` and `stop mission` commands always open an explicit `AlertDialog` confirmation prompt before invoking `startMission()` or `stopMission()`.
- **Drive-Mode Safety Separation**: In ELMS DRIVE (`driver_dashboard_screen.dart`), interactive voice command controls are hidden whenever `isDriveMode` is active (`>= 10 km/h` enter, `<= 4 km/h` exit), while automated spoken advisory phrasing remains active unless muted.
- **Speech Configuration**: Configurable speech rate (`0.35–0.85`), pitch (`0.75–1.35`), volume, language selector (`en`/`te`/`ta`), and offline sample playback (`playSample()` / `previewAlertSample()`).
- **Supported Intents**: Start/Stop mission (confirmed), Find nearby hospitals, Show destination, Distance & ETA, Repeat advisory, Why this advisory, Connection status, Change language (EN/TE/TA), Stop voice announcements, Mission summary.
- **Automated Verification**: `CommandVoiceAssistant` EN/TE/TA intent tests PASS in `emergency_app`; `Driver deterministic voice commands` tests PASS in `driver_app`.
- **Remaining Blocker**: Physical device Android TTS engine pronunciation verification for native Telugu & Tamil voices (`BLOCKED` without physical Android devices).
