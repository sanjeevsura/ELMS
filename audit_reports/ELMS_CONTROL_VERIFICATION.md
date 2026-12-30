# ELMS CONTROL Verification Report (`elms_control/`)

**Serving Path:** Mounted at `/control/` via `backend/app/main.py`  
**Verification Evidence:** `master_live_results.json` (`HTTP 200`), `control_desktop.png` (`1280x860`), `control_mobile.png` (`390x844`)

## Implemented & Verified Features
- **Role-Based Session Switcher & Revocation (`index.html`, `app.js`)**: Allows switching between `authority`, `researcher`, and `emergency` sessions (`/api/auth/session`), displays session expiration timestamp, and revokes the bearer token cleanly on **Sign Out** (`/api/auth/revoke`).
- **System Overview & Live Operations Map**: Displays real active emergencies, fresh vs total participating vehicles, live alerts, confirmed receipts, live acknowledgements, enrolled emergency units, active WebSocket connections, and Leaflet corridor visualization.
- **Emergency Unit Management & Privacy**: Authorizes/enrolls units (`AMBULANCE`, `FIRE`, `POLICE`) via `/api/admin/emergency-vehicles` and renders pseudonymous participating vehicles with `fcm_token`/`device_token` stripped on `/api/admin/vehicles`.
- **Analytics & Reports Tab (`tab-analytics`)**: Queries `/api/admin/analytics?range_window=daily|weekly|monthly` and exports genuine JSON, CSV, or printable PDF reports without fabricating empty numbers.
- **Cached Emergency Facilities Tab (`tab-facilities`)**: Searchable table across Hospitals, Fire Stations, and Police Stations via `/api/facilities/search`, labeled as cached coordinate reference.
- **Isolated Research Lab (`tab-research`)**: Runs all `18` isolated synthetic scenarios (`N=2..10,000`), provides a tick replay scrubber, and exports multi-scale benchmark CSVs (`N=4..10,000`).
