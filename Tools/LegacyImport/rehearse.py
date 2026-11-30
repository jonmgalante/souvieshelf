#!/usr/bin/env python3
"""Rehearse an owner-bound transfer on disposable Core Data stores. All receipts are private."""
import argparse
import base64
import hashlib
import json
import os
import selectors
import subprocess
from datetime import datetime
from pathlib import Path
from uuid import UUID

from prepare import load, write_json


def check(condition, message):
    if not condition:
        raise ValueError(message)


def uid(value):
    return str(UUID(value)) if value is not None else None


def digest(data):
    return hashlib.sha256(data).hexdigest()


def source_audit(raw_trips, raw_items, package, index_file):
    source = load(package / "content.json")
    references = load(index_file) if index_file else {}
    original_digests = set()
    unresolved = 0
    for table, path in (("trips", raw_trips), ("souvenirs", raw_items)):
        rows = load(path)
        check(len(source[table]) == len(rows), f"Source row count changed in {table}")
        for raw, prepared in zip(rows, source[table]):
            media = "images" if table == "souvenirs" else "cover_image"
            for key, value in prepared.items():
                if key != media:
                    check(raw.get(key) == value, f"Source value changed in {table}.{key}")
            if table == "souvenirs":
                entries, outputs = raw.get(media) or [], prepared[media]
            else:
                entries = [raw[media]] if raw.get(media) else []
                outputs = [prepared[media]] if prepared[media] else []
            check(len(entries) == len(outputs), "Source image count changed during preparation")
            for original, output in zip(entries, outputs):
                if not output.get("sha256"):
                    unresolved += 1
                    continue
                if original.startswith("data:"):
                    blob = base64.b64decode("".join(original.split(",", 1)[1].split()), validate=True)
                else:
                    entry = references[raw["user_id"]][original]
                    root = index_file.parent.resolve()
                    file = (root / entry["path"]).resolve()
                    check(file.is_relative_to(root), "Reference escapes verified archive")
                    blob = file.read_bytes()
                    check(digest(blob) == entry["sha256"], "Archived reference checksum differs")
                sha = digest(blob)
                check(output["sha256"] == sha and (package / "originals" / sha).read_bytes() == blob,
                      "Archived source bytes changed")
                original_digests.add(sha)
    return source, {"tripTableSHA256": digest(raw_trips.read_bytes()), "souvenirTableSHA256": digest(raw_items.read_bytes()),
                    "verifiedOriginals": sorted(original_digests), "unresolvedImageReferences": unresolved}


def counts(trips, items, native=False):
    return dict(trips=len(trips), souvenirs=len(items),
                photos=sum(len(r["photos" if native else "images"]) for r in items),
                tripLinks=sum(bool(r["trip" if native else "trip_id"]) for r in items),
                explicitCovers=sum(bool(r["cover" if native else "cover_image"]) for r in trips),
                withoutPhotos=sum(not r["photos" if native else "images"] for r in items))


def identities(snap):
    ids = {}
    for table in ("trips", "souvenirs"):
        for row in snap[table]:
            key = (table, uid(row["source"]))
            ids[key] = uid(row["native"])
            for photo in row.get("photos", []):
                ids[key + (photo["index"],)] = uid(photo["native"])
    check(len(set(ids.values())) == len(ids) and None not in ids.values(), "Duplicate native object identity")
    return ids


def audit_image(stored, source):
    check(stored and stored["original"] == source["sha256"], "Original hash or image order differs")
    check(all(0 < n <= 2048 for n in stored["displayPixels"]) and stored["thumbnailPixels"] == [320, 320],
          "Unexpected JPEG dimensions")
    check(all(len(stored[key]) == 64 for key in ("displaySHA256", "thumbnailSHA256")), "Missing rendition checksum")


def reconcile(snap, trips, items, binding, issues, edited=None):
    owner = uid(binding["owner"])
    check(uid(snap["library"]) == uid(binding["library"]), "Destination library changed")
    blocked = {(issue["entity"], uid(issue["record"])) for issue in issues}
    trip_keys = {}
    for table, entity, rows in (("trips", "Trip", trips), ("souvenirs", "Souvenir", items)):
        expected = {uid(r["id"]): r for r in rows if (entity, uid(r["id"])) not in blocked}
        saved = {uid(r["source"]): r for r in snap[table]}
        check(len(saved) == len(snap[table]) and saved.keys() == expected.keys(), f"Unexpected {table} IDs")
        for key, r in expected.items():
            s = saved[key]
            check(uid(s["owner"]) == owner and s["name"] == r["name"], "Owner or title changed")
            for native_key, source_key in (("createdAt", "created_at"), ("updatedAt", "updated_at")):
                if native_key == "updatedAt" and key in (edited or {}) and table == "souvenirs":
                    continue
                original = r[source_key]
                if original is None:
                    check(s[native_key] is None, "Unknown timestamp changed")
                else:
                    stamp = datetime.fromisoformat(original.replace("Z", "+00:00")).timestamp()
                    check(abs(s[native_key] - stamp) < 0.001, "Timestamp changed")
            if table == "trips":
                trip_keys[key] = uid(s["native"])
                for k in ("start", "end"):
                    check(s[k] == s[k + "UTC"] == r[k + "_date"], "Trip calendar day changed")
                if r["cover_image"]:
                    audit_image(s["cover"], r["cover_image"])
                else:
                    check(s["cover"] is None, "Unexpected explicit cover")
                continue
            check(s["day"] == s["dayUTC"] == r["date_acquired"], "Acquisition day changed")
            check(s["notes"] == (edited or {}).get(key, r["notes"]), "Native story differs")
            check(s["address"] == s["placeName"] == r["address"] and s["city"] == r["city"]
                  and s["country"] == r["country"], "Acquisition place changed")
            check((json.loads(s["categories"]) if s["categories"] is not None else None) == r["categories"],
                  "Category list changed")
            for axis in ("latitude", "longitude"):
                check(s[axis] == (r[axis] or 0) and s["source" + axis.title()] == r[axis], "Coordinates changed")
            trip = uid(r["trip_id"])
            check(uid(s["trip"]) == uid(s["sourceTrip"]) == trip and uid(s["nativeTrip"]) == trip_keys.get(trip)
                  and uid(s["tripOwner"]) == (owner if trip else None), "Wrong trip link or owner")
            check(len(s["photos"]) == s["sourcePhotoCount"] == len(r["images"]), "Photo count differs")
            for index, (photo, original) in enumerate(zip(s["photos"], r["images"])):
                check(photo["index"] == index and photo["primary"] == (index == 0), "Photo order or primary changed")
                audit_image(photo["image"], original)
                check(photo["pixels"] == photo["image"]["displayPixels"], "Stored display dimensions differ")
    totals = counts(snap["trips"], snap["souvenirs"], native=True)
    check(snap["storePhotos"] == totals["photos"], "Orphan or foreign photos in store")
    identities(snap)
    return totals


def run(tool, package, plan, source, output, archive_audit):
    output.mkdir(mode=0o700, parents=True, exist_ok=False)
    owners = {uid(b["owner"]) for b in plan}
    check(plan and len(owners) == len(plan) == len({uid(b["library"]) for b in plan}), "Bind each owner to a separate library")
    def source_owner(row):
        try:
            return uid(row["user_id"])
        except (TypeError, ValueError, AttributeError):
            return None
    all_rows = [r for key in ("trips", "souvenirs") for r in source[key]]
    source_owners = {source_owner(row) for row in all_rows}
    check(owners <= source_owners, "Unknown owner in plan")
    report = {"package": str(package), "originals": str(package / "originals"), "archiveAudit": archive_audit,
              "ownersOutsidePlan": sorted(source_owners - owners - {None}),
              "unidentifiedSourceRows": sum(source_owner(r) is None for r in all_rows), "owners": []}
    all_ids = set()
    for number, binding in enumerate(plan, 1):
        owner = uid(binding["owner"])
        directory = output / f"owner-{number}"
        directory.mkdir()
        trips, items = ([row for row in source[table] if source_owner(row) == owner] for table in ("trips", "souvenirs"))
        result = {"binding": binding, "source": counts(trips, items)}
        report["owners"].append(result)

        def argv(action, dest, *args):
            return [str(tool), action, str(package), str(directory / dest), owner, binding["library"], *map(str, args)]

        def invoke(action, dest="fresh", *args):
            child = subprocess.run(argv(action, dest, *args), capture_output=True, text=True, check=True)
            return json.loads(child.stdout) if child.stdout.strip() else None

        def record(label, content):
            write_json(directory / (label + ".json"), content)
            return content

        def inserted(receipt):
            return sum(receipt[key]["inserted"] for key in ("trips", "souvenirs"))

        invoke("init")
        fresh = record("fresh-receipt", invoke("import"))
        first = record("fresh-store", invoke("snapshot"))
        result["destination"] = reconcile(first, trips, items, binding, fresh["issues"])
        total = result["destination"]["trips"] + result["destination"]["souvenirs"]
        check(inserted(fresh) == total, "Fresh insertion count differs")
        result["fresh"] = fresh
        ids = set(identities(first).values())
        check(all_ids.isdisjoint(ids), "Two owners share a native identity")
        all_ids.update(ids)

        repeat = record("repeat-receipt", invoke("import"))
        second = record("repeat-store", invoke("snapshot"))
        check(first == second and inserted(repeat) == 0, "Repeat changed the destination")
        result["repeat"] = repeat

        if total < 2:
            result["resume"] = {"status": "No partial checkpoint possible with fewer than two importable rows"}
        else:
            invoke("init", "interrupted")
            stop = min(total - 1, result["destination"]["trips"] + 1)
            with subprocess.Popen(argv("import", "interrupted", "pause-after", stop), stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True) as process:
                try:
                    with selectors.DefaultSelector() as reads:
                        reads.register(process.stdout, selectors.EVENT_READ)
                        check(reads.select(60), "Timed out waiting for a committed row")
                        line = process.stdout.readline()
                        check(line and json.loads(line)["checkpoint"] == stop, "Import never reached checkpoint")
                finally:
                    process.kill()
                    process.wait(timeout=15)
            partial = record("interrupt-store", invoke("snapshot", "interrupted"))
            partial_ids = identities(partial)
            partial_total = len(partial["trips"]) + len(partial["souvenirs"])
            check(partial_total == stop, "Recovered the wrong number of committed rows")
            resume = record("resume-receipt", invoke("import", "interrupted"))
            final = record("resume-store", invoke("snapshot", "interrupted"))
            check(reconcile(final, trips, items, binding, resume["issues"]) == result["destination"],
                  "Resumed destination differs from the fresh import")
            final_ids = identities(final)
            check(all(final_ids[k] == v for k, v in partial_ids.items()), "Resume replaced committed rows or photos")
            check(inserted(resume) == total - stop, "Resume insertion count differs")
            result["resume"] = {"committedAtTermination": stop, "photosAtTermination": partial["storePhotos"], **resume}

        if first["souvenirs"]:
            chosen = min(first["souvenirs"], key=lambda r: uid(r["source"]))
            key = uid(chosen["source"])
            story = (chosen["notes"] or "") + " [Edited on the native rehearsal shelf]"
            story_file = directory / "edited-story.txt"
            story_file.write_text(story, encoding="utf-8")
            invoke("edit-story", "fresh", key, story_file)
            edited = record("edited-store", invoke("snapshot"))
            after = record("edit-retry-receipt", invoke("import"))
            after_edit = record("edit-retry-store", invoke("snapshot"))
            reconcile(after_edit, trips, items, binding, after["issues"], {key: story})
            check(edited == after_edit and inserted(after) == 0 and identities(first) == identities(after_edit),
                  "Retry changed the native edit or object identities")
            result["editRetry"] = {"editedSourceID": key, "storyPreserved": True, **after}
        else:
            result["editRetry"] = {"status": "No importable souvenir to edit"}

        other = next((value for value in sorted(owners) if value != owner), None)
        if other:
            wrong = argv("import", "fresh")
            wrong[4] = other
            refused = subprocess.run(wrong, capture_output=True, text=True)
            check(refused.returncode != 0 and "binding" in refused.stderr, "Wrong source owner was accepted")
            result["wrongOwnerRejected"] = True
        write_json(output / "report.json", report)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("tool", "package", "plan", "trips", "souvenirs", "output"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--references", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    source, audit = source_audit(args.trips, args.souvenirs, args.package, args.references)
    run(args.tool.resolve(), args.package.resolve(), load(args.plan), source, args.output, audit)
    print(args.output / "report.json")
