"""Generate distinct high-entropy staging pairing tokens outside the repository.

Outputs never contain production credentials. Keep the plaintext pairing file
private and enter only the hash JSON in the cloud service settings.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets

IDENTITIES = {
    "emergency": ("STG_AMB001", "STG_FIRE001", "STG_POL001"),
    "driver": ("STG_DRIVER001", "STG_CITIZEN001"),
}


def private_write(path, data):
    # Exclusive creation prevents unintentionally replacing an existing key.
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as file:
        json.dump(data, file, indent=2)
        file.write("\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output-dir", required=True, type=Path,
                        help="a new private folder outside your ELMS checkout")
    args = parser.parse_args()
    target = args.output_dir.expanduser().resolve()
    repo = Path(__file__).resolve().parent.parent
    if target == repo or repo in target.parents:
        parser.error("Do not put pairing tokens anywhere inside the checkout.")
    target.mkdir(mode=0o700, parents=True, exist_ok=False)
    tokens = {role: {subject: secrets.token_urlsafe(48) for subject in subjects}
              for role, subjects in IDENTITIES.items()}
    hashes = {role: {subject: hashlib.sha256(token.encode("ascii")).hexdigest()
                     for subject, token in items.items()} for role, items in tokens.items()}
    private_write(target / "pairing-private.json", tokens)
    private_write(target / "credential-hashes.json", hashes)
    print("Created private pairing and credential hash files. Keep both out of Git.")


if __name__ == "__main__":
    main()
