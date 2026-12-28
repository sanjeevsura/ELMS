"""Create named offline emergency facility records from the Geofabrik South India OSM extract.

Install osmium==4.4.0. Verify the source archive's published checksum first.
Records are map points, not verified entrances, operating hours, dispatch
availability, or proof an emergency department is accepting patients.
"""
from __future__ import annotations
import argparse
import gzip
import hashlib
import json
from pathlib import Path

import osmium

SOURCE = "https://download.geofabrik.de/asia/india/southern-zone.html"


def category(tags):
    if tags.get("amenity") == "fire_station":
        return "fire_station"
    if tags.get("amenity") == "police":
        return "police"
    if (tags.get("emergency") == "emergency_ward" or tags.get("healthcare") == "emergency_ward"
            or ((tags.get("amenity") == "hospital" or tags.get("healthcare") == "hospital")
                and tags.get("emergency") == "yes")):
        return "emergency_department"
    return None


class Facilities(osmium.SimpleHandler):
    def __init__(self):
        super().__init__()
        self.rows = []

    def add(self, obj, lat, lon, kind, element):
        name = obj.tags.get("name:en") or obj.tags.get("name")
        if not name or not (-90 <= lat <= 90 and -180 <= lon <= 180):
            return
        aliases = sorted({v for v in (obj.tags.get("name"), obj.tags.get("name:ta"),
                         obj.tags.get("name:te"), obj.tags.get("name:kn"), obj.tags.get("name:ml"))
                          if v and v != name})
        self.rows.append([f"facility-{element}{obj.id}", kind, name, " | ".join(aliases), round(lat, 5), round(lon, 5)])

    def node(self, n):
        kind = category(n.tags)
        if kind and n.location.valid():
            self.add(n, n.location.lat, n.location.lon, kind, "n")

    def way(self, w):
        kind = category(w.tags)
        if not kind:
            return
        coords = [(n.location.lat, n.location.lon) for n in w.nodes if n.location.valid()]
        if coords:
            self.add(w, sum(x[0] for x in coords) / len(coords), sum(x[1] for x in coords) / len(coords), kind, "w")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pbf", type=Path)
    parser.add_argument("directory", type=Path)
    args = parser.parse_args()
    reader = osmium.io.Reader(str(args.pbf))
    snapshot = reader.header().get("osmosis_replication_timestamp")
    reader.close()
    if not snapshot:
        raise ValueError("Source must contain replication timestamp")
    handler = Facilities()
    for obj in osmium.FileProcessor(str(args.pbf)).with_locations("flex_mem").with_filter(
        osmium.filter.KeyFilter("amenity", "emergency", "healthcare")
    ):
        if obj.is_node():
            handler.node(obj)
        elif obj.is_way():
            handler.way(obj)
    rows = []
    seen = set()
    for row in sorted(handler.rows, key=lambda x: (x[1], x[2].casefold(), x[0])):
        key = (row[1], row[2].casefold(), round(row[4], 3), round(row[5], 3))
        if key not in seen:
            rows.append(row)
            seen.add(key)
    counts = {kind: sum(r[1] == kind for r in rows) for kind in ("fire_station", "police", "emergency_department")}
    if counts["fire_station"] == 0 or counts["police"] == 0:
        raise ValueError("Missing real named station categories")
    data = gzip.compress(json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode(), mtime=0)
    index_path = args.directory / "index.json"
    index = json.loads(index_path.read_text())
    filename = "facilities.bin"
    (args.directory / filename).write_bytes(data)
    index["facilities"] = {"file": filename, "records": len(rows), "counts": counts,
                            "snapshot": snapshot, "source": SOURCE,
                            "source_sha256": hashlib.file_digest(args.pbf.open("rb"), "sha256").hexdigest(),
                            "asset_sha256": hashlib.sha256(data).hexdigest(),
                            "license": "ODbL-1.0"}
    index_path.write_text(json.dumps(index, indent=2) + "\n")
    print(json.dumps(index["facilities"], indent=2))


if __name__ == "__main__":
    main()
