"""
Database backup and restore utility for ELMS MongoDB collections with SHA-256 verification.

Usage:
  C:\\Python314\\python.exe scripts/backup_restore.py backup --out backups/elms_backup.json
  C:\\Python314\\python.exe scripts/backup_restore.py restore --in backups/elms_backup.json
"""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path
from typing import Any, Dict, List

from pymongo import MongoClient

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from app.config import get_settings
from app.utils.time_utils import utc_iso

COLLECTIONS: List[str] = [
    "emergencies",
    "emergency_vehicles",
    "vehicles",
    "alerts",
    "notification_receipts",
    "acknowledgements",
    "audit_events",
    "research_experiments",
]


def backup_database(uri: str, db_name: str, out_path: Path) -> Dict[str, Any]:
    client = MongoClient(uri, serverSelectionTimeoutMS=2500)
    db = client[db_name]
    db.command("ping")

    collections_dump: Dict[str, List[Dict[str, Any]]] = {}
    counts: Dict[str, int] = {}
    for col in COLLECTIONS:
        docs = list(db[col].find({}, {"_id": 0}))
        collections_dump[col] = docs
        counts[col] = len(docs)

    payload_bytes = json.dumps(collections_dump, sort_keys=True, default=str).encode("utf-8")
    digest = hashlib.sha256(payload_bytes).hexdigest()

    bundle = {
        "database_name": db_name,
        "schema_version": get_settings().SCHEMA_VERSION,
        "exported_at": utc_iso(),
        "sha256_collections": digest,
        "counts": counts,
        "collections": collections_dump,
    }
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps(bundle, indent=2, default=str), encoding="utf-8")
    client.close()
    return {"out_path": str(out_path), "sha256": digest, "counts": counts}


def restore_database(uri: str, db_name: str, in_path: Path) -> Dict[str, Any]:
    bundle = json.loads(in_path.read_text(encoding="utf-8"))
    collections_dump = bundle.get("collections", {})
    payload_bytes = json.dumps(collections_dump, sort_keys=True, default=str).encode("utf-8")
    actual_sha = hashlib.sha256(payload_bytes).hexdigest()
    expected_sha = bundle.get("sha256_collections")
    if expected_sha and actual_sha != expected_sha:
        raise ValueError(f"Backup integrity mismatch: expected {expected_sha}, got {actual_sha}")

    client = MongoClient(uri, serverSelectionTimeoutMS=2500)
    db = client[db_name]
    db.command("ping")

    restored_counts: Dict[str, int] = {}
    for col, docs in collections_dump.items():
        if not docs:
            restored_counts[col] = 0
            continue
        db[col].delete_many({})
        db[col].insert_many(docs)
        restored_counts[col] = len(docs)

    client.close()
    return {"restored": True, "counts": restored_counts}


def main() -> None:
    settings = get_settings()
    parser = argparse.ArgumentParser(description="ELMS MongoDB backup and restore CLI.")
    sub = parser.add_subparsers(dest="cmd", required=True)
    b = sub.add_parser("backup")
    b.add_argument("--uri", default=settings.MONGODB_URI)
    b.add_argument("--db", default=settings.DATABASE_NAME)
    b.add_argument("--out", required=True)

    r = sub.add_parser("restore")
    r.add_argument("--uri", default=settings.MONGODB_URI)
    r.add_argument("--db", default=settings.DATABASE_NAME)
    r.add_argument("--in", dest="in_path", required=True)

    args = parser.parse_args()
    if args.cmd == "backup":
        print(json.dumps(backup_database(args.uri, args.db, Path(args.out)), indent=2))
    else:
        print(json.dumps(restore_database(args.uri, args.db, Path(args.in_path)), indent=2))


if __name__ == "__main__":
    main()
