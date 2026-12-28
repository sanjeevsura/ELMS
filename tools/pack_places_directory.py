"""Pack the reproducible ODbL directory into small gzip binary chunks.

Usage: python tools/pack_places_directory.py <exported directory> <app assets/places>
"""
import argparse
import gzip
import hashlib
import json
from pathlib import Path


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    meta = json.loads((args.source / "index.json").read_text())
    rows = [row for name in meta.pop("shards") for row in json.loads((args.source / name).read_text())]
    raw = json.dumps(rows, ensure_ascii=False, separators=(",", ":")).encode()
    packed = gzip.compress(raw, compresslevel=9, mtime=0)
    args.output.mkdir(parents=True, exist_ok=True)
    names = []
    for start in range(0, len(packed), 120000):
        name = f"directory_{len(names):03d}.bin"
        (args.output / name).write_bytes(packed[start:start + 120000])
        names.append(name)
    meta.update(
        chunks=names,
        compressed_bytes=len(packed),
        uncompressed_bytes=len(raw),
        records=len(rows),
        directory_sha256=hashlib.sha256(raw).hexdigest(),
    )
    (args.output / "index.json").write_text(json.dumps(meta, indent=2) + "\n")
    print(f"{len(rows)} OSM records, {len(packed)} compressed bytes, {len(names)} chunks")


if __name__ == "__main__":
    main()
