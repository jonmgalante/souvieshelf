#!/usr/bin/env python3
"""Normalize verified local table exports. Media references never trigger network requests."""
import argparse
import base64
import binascii
import hashlib
import json
import os
from pathlib import Path


def write_json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8")


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def prepare(souvenirs_file, trips_file, output, references_file=None):
    os.umask(0o077)
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    originals = output / "originals"
    originals.mkdir(mode=0o700)
    references = load(references_file) if references_file else {}

    def asset(value, owner):
        # Keep an unresolved member in its original slot so the importer can quarantine the whole row.
        if not isinstance(value, str):
            return {"issue": "Missing image reference"}
        try:
            if value.startswith("data:"):
                header, encoded = value.split(",", 1)
                if not header.lower().endswith(";base64"):
                    raise ValueError
                raw = base64.b64decode("".join(encoded.split()), validate=True)
            else:
                entry = references.get(owner, {}).get(value)
                if not entry:
                    raise ValueError
                root = references_file.parent.resolve()
                path = (root / entry["path"]).resolve()
                if not path.is_relative_to(root) or not path.is_file():
                    raise ValueError
                raw = path.read_bytes()
                if hashlib.sha256(raw).hexdigest() != entry["sha256"]:
                    raise ValueError
            if not raw:
                raise ValueError
        except (OSError, ValueError, KeyError, binascii.Error):
            return {"issue": "Unresolved or unverified archived image",
                    "reference_hash": hashlib.sha256(value.encode()).hexdigest()}
        digest = hashlib.sha256(raw).hexdigest()
        target = originals / digest
        if not target.exists():
            target.write_bytes(raw)
        return {"sha256": digest}

    def rows(file, columns):
        data = load(file)
        if not isinstance(data, list):
            raise ValueError(f"Expected a JSON table array in {file.name}")
        if any(not isinstance(row, dict) or not set(columns).issubset(row) for row in data):
            raise ValueError(f"Incomplete row or missing export columns in {file.name}")
        return [{key: row[key] for key in columns} for row in data]

    common = ("user_id", "id", "name", "created_at", "updated_at")
    trips = rows(trips_file, common + ("start_date", "end_date", "cover_image"))
    for row in trips:
        if row["cover_image"] is not None and row["cover_image"] != "":
            row["cover_image"] = asset(row["cover_image"], row["user_id"])
        else:
            row["cover_image"] = None
    souvenirs = rows(souvenirs_file, common + ("notes", "trip_id", "date_acquired", "address", "city", "country",
                                               "categories", "latitude", "longitude", "images"))
    for row in souvenirs:
        images = row["images"] if row["images"] is not None else []
        if not isinstance(images, list):
            raise ValueError("Expected an ordered array of souvenir images")
        row["images"] = [asset(value, row["user_id"]) for value in images]
    write_json(output / "content.json", {"format": 1, "trips": trips, "souvenirs": souvenirs})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--souvenirs", type=Path, required=True)
    parser.add_argument("--trips", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--references", type=Path, help="Optional archived owner/reference -> {path,sha256} index")
    args = parser.parse_args()
    prepare(args.souvenirs, args.trips, args.output, args.references)
