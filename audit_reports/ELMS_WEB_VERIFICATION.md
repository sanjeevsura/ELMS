# ELMS WEB Verification Report (`elms_web/`)

**Serving Path:** Mounted at `/web/` via `backend/app/main.py`  
**Verification Evidence:** `master_live_results.json` (`HTTP 200`), `web_mobile.png` (`390x844` Edge headless)

## Implemented & Verified Features
- **Browser Participation Safety & Geolocation Fix (`elms_web/app.js`)**: Removed the unsafe hardcoded fallback coordinates on geolocation failure; the PWA now refuses to register fake coordinates if `navigator.geolocation` is unsupported or denied, and visibly states why tracking cannot start.
- **Explicit Limitation Disclosure (`elms_web/index.html`)**: Clearly discloses that PWA monitoring works **only while the tab stays open in the foreground** and is not equivalent to the native mobile background service.
- **Offline Application Shell & PWA Manifest (`sw.js`, `manifest.json`, `icon.svg`)**: Caches `/web/`, `/web/index.html`, `/web/app.js`, `/web/manifest.json`, and `/web/icon.svg` on Service Worker install, falling back to cached shell when offline.
- **Advisory History, Language & Compatibility Checks**: Tracks received advisories during the browser session, supports English/Telugu/Tamil phrasing, inspects WebSocket/Geolocation/Notification/ServiceWorker API availability, and supports complete consent withdrawal & purge.
- **Mobile Viewport CSS Overflow Fix (`elms_web/index.html`)**: Visual inspection of `web_mobile.png` caught slight right-edge overflow at `390px` caused by default `<input>` minimum intrinsic width; fixed with `min-width: 0; max-width: 100%; overflow-wrap: anywhere;` and `overflow-x: hidden`.
