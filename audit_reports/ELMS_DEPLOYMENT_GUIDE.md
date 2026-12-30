# ELMS Deployment Guide & Operations Checklist

## 1. Repository Infrastructure Ready
- Container build: `backend/Dockerfile`
- Stack orchestration: `docker-compose.yml` (MongoDB + FastAPI `ELMS CORE` + Nginx TLS proxy)
- Reverse proxy: `deploy/nginx.conf` (HTTPS + WSS Upgrade headers)
- Environment template: `backend/.env.example` (includes `SAFETY_STRICT_NON_DIRECTIONAL=true`, `ENFORCE_EMERGENCY_UNIT_REGISTRY=true`, `ALLOW_FALLBACK_GEO_QUERY=false`)
- Database backup/restore: `backend/scripts/backup_restore.py` (verified exit code `0` with SHA-256 verification)
- CI pipeline: `.github/workflows/ci.yml`

## 2. Hosting Notes (Free/Low-Cost Prototype Considerations)
- No paid cloud hosting was purchased or deployed in this session (requires user account authorization & domain/TLS setup).
- Free-tier PaaS instances typically enforce sleep/cold-start timeouts (`30–60s` cold wake), memory caps (`512 MB`), and idle WebSocket connection limits — suitable for academic demonstrations, **not** safety-critical emergency dispatch.
- For multi-worker scaling (`--workers > 1`), externalize `ws_manager` pub/sub and `GpsEmaFilter` state to Redis before horizontal scaling.

## 3. Pre-Production Launch Steps
1. Place Firebase Admin credentials at `backend/firebase-service-account.json` (`ENABLE_FCM=true`).
2. Generate strong `AUTH_SECRET_KEY`, restrict `CORS_ORIGINS`, configure MongoDB SCRAM credentials & TLS certs under `deploy/certs/`.
3. Remove `android:usesCleartextTraffic="true"` from production Android flavor manifests once HTTPS/WSS domain is active.
