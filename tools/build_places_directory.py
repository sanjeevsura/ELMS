"""Create the offline ELMS map directory from an authorized Geofabrik OSM PBF.

Install pyosmium (pip install osmium==4.4.0). Example:
python tools/build_places_directory.py southern-zone-latest.osm.pbf emergency_app/assets/places
Data: OpenStreetMap contributors, ODbL 1.0, https://www.openstreetmap.org/copyright.
This derived directory is a map snapshot, not a clinical readiness or navigation dataset.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

import osmium

SOURCE = "https://download.geofabrik.de/asia/india/southern-zone.html"
PLACE_TYPES = {"city", "town", "village", "hamlet", "suburb", "locality"}

class Directory(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.rows = []

    def add(self, obj, lat, lon, osm_type):
        tags = obj.tags
        hospital = tags.get("amenity") == "hospital" or tags.get("healthcare") == "hospital"
        place = tags.get("place")
        if not hospital and place not in PLACE_TYPES:
            return
        name = tags.get("name:en") or tags.get("name")
        if not name or not (-90 <= lat <= 90 and -180 <= lon <= 180):
            return
        aliases = sorted({v for v in (tags.get("name"), tags.get("name:ta"), tags.get("name:te"), tags.get("name:kn"), tags.get("name:ml")) if v and v != name})
        # Public map point/approximate center only, not a verified entrance.
        self.rows.append([f"{osm_type}{obj.id}", "hospital" if hospital else place, name, " | ".join(aliases), round(lat, 5), round(lon, 5)])

    def node(self, n):
        if n.location.valid():
            self.add(n, n.location.lat, n.location.lon, "n")

    def way(self, w):
        t = w.tags
        if t.get("amenity") != "hospital" and t.get("healthcare") != "hospital" and t.get("place") not in PLACE_TYPES:
            return
        coords = [(n.location.lat, n.location.lon) for n in w.nodes if n.location.valid()]
        if not coords:
            return
        self.add(w, sum(x[0] for x in coords) / len(coords), sum(x[1] for x in coords) / len(coords), "w")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pbf", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    reader = osmium.io.Reader(str(args.pbf))
    snapshot = reader.header().get("osmosis_replication_timestamp")
    reader.close()
    if not snapshot:
        raise ValueError("Source has no replication timestamp")
    handler = Directory()
    processor = osmium.FileProcessor(str(args.pbf)).with_locations("flex_mem").with_filter(
        osmium.filter.KeyFilter("amenity", "healthcare", "place")
    )
    for obj in processor:
        if obj.is_node():
            handler.node(obj)
        elif obj.is_way():
            handler.way(obj)
    # Drop effectively duplicate mapped nodes/areas of the same name/type;
    # do not merge distinct facilities sharing a name farther away.
    rows = []
    seen = set()
    for row in sorted(handler.rows, key=lambda x: (x[1] != "hospital", x[2].casefold(), x[0])):
        key = (row[1], row[2].casefold(), round(row[4], 3), round(row[5], 3))
        if key not in seen:
            rows.append(row)
            seen.add(key)
    args.output.mkdir(parents=True, exist_ok=True)
    names = []
    # Small shards keep source control and device loading bounded.
    batch = []
    batch_bytes = 2
    def flush():
        if not batch:
            return
        name = f"places_{len(names):03d}.json"
        (args.output / name).write_text(json.dumps(batch, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        names.append(name)
        batch.clear()
    for row in rows:
        encoded = json.dumps(row, ensure_ascii=False, separators=(",", ":")).encode()
        if batch_bytes + len(encoded) + 1 > 60000 and batch:
            flush()
            batch_bytes = 2
        batch.append(row)
        batch_bytes += len(encoded) + 1
    flush()
    meta = {
        "source": SOURCE, "snapshot": snapshot,
        "license": "ODbL-1.0", "attribution": "© OpenStreetMap contributors",
        "coverage": "Geofabrik India Southern Zone named hospital/settlement map features (nodes and ways)",
        "source_sha256": hashlib.file_digest(args.pbf.open("rb"), "sha256").hexdigest(),
        "hospital_count": sum(x[1] == "hospital" for x in rows),
        "place_count": sum(x[1] != "hospital" for x in rows),
        "shards": names,
    }
    (args.output / "index.json").write_text(json.dumps(meta, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(meta, indent=2))

if __name__ == "__main__":
    main()
