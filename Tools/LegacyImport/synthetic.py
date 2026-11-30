#!/usr/bin/env python3
"""Create two entirely synthetic source shelves with overlapping IDs and native edge cases."""
import argparse
import base64
import os
from pathlib import Path
from prepare import write_json

ROOT = Path(__file__).resolve().parents[2]
PHOTOS = ROOT / "SouvieShelfTests/Fixtures/Gallery"
A = "a0000000-0000-4000-8000-000000000001"
B = "b0000000-0000-4000-8000-000000000002"


def uid(index):
    return f"c0000000-0000-4000-8000-{index:012d}"


def image(name):
    return "data:image/jpeg;base64," + base64.b64encode((PHOTOS / f"{name}.jpg").read_bytes()).decode()


def generate(folder):
    os.umask(0o077)
    folder.mkdir(parents=True, exist_ok=False)
    plate, octopus, camel = (image(name) for name in ["plate", "octopus", "camel"])
    def common(owner, index, name):
        return dict(user_id=owner, id=uid(index), name=name, created_at="2022-03-04T10:20:30Z",
                    updated_at="2024-01-02T12:00:00.123Z")
    def trip(owner, index, name, cover):
        return dict(common(owner, index, name), start_date="2020-02-29", end_date="2020-03-02", cover_image=cover)
    def souvenir(owner, index, name, trip_id, photos, day=None, lat=None, lon=None):
        return dict(common(owner, index, name), trip_id=uid(trip_id) if trip_id else None, images=photos,
                    notes="The potter wrapped each arm in paper." if photos else None, date_acquired=day,
                    categories=["Ceramics", "Ceramics", " Glaze / 青 "] if photos else [],
                    address="  Via della Ceramica  7\nScala B  " if photos else None,
                    city="Ravello" if photos else None, country="Italy" if photos else None,
                    latitude=lat, longitude=lon)
    write_json(folder / "trips.json", [
        trip(A, 10, "Amalfi Coast", plate), trip(A, 11, "Empty trip with cover", camel),
        trip(B, 10, "Amalfi Coast", None)])
    write_json(folder / "souvenirs.json", [
        souvenir(A, 20, "Ceramic octopus", 10, [octopus, plate], "2020-02-29", 0, 12.5),
        souvenir(A, 21, "Undated ferry ticket", 10, [], None, 0, 0),
        souvenir(A, 22, "Market keepsake", None, [camel], None, None, None),
        souvenir(B, 20, "Ceramic octopus", 10, [camel, octopus], "2019-07-08", 45.5, 0),
        souvenir(B, 23, "Paper wrapping", None, [], None, None, None)])
    write_json(folder / "plan.json", [
        {"alias": "Shelf A", "owner": A, "library": "d0000000-0000-4000-8000-000000000001"},
        {"alias": "Shelf B", "owner": B, "library": "d0000000-0000-4000-8000-000000000002"}])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    generate(parser.parse_args().output)
