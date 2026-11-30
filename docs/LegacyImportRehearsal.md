# Legacy import rehearsal

The macOS command in `Tools/LegacyImport` writes an isolated SQLite library using the iPhone app’s Core Data model. The checkout contains a generator for two synthetic shelves. The verified family archive, owner decisions and real reconciliation receipts belong in a private folder outside the checkout. The family rehearsals await the Prompt 0 archive and its independent restore manifest.

## Field mapping

| Archived source | Core Data destination and verification |
| --- | --- |
| `user_id` and trip or souvenir `id` | Each row gets a native UUID. The library, entity, source owner UUID and source record UUID identify a retry. A sorted source-row fingerprint distinguishes an unchanged archive from a changed source. Comparing names plays no role in matching. |
| `trip_id` | Keep the source trip UUID and resolve the native relationship against trips from the same owner in the same library. A missing, deleted or unresolved parent holds back its new child. |
| `name`, `notes`, creation and update timestamps | Copy the exact title, story and instants. Missing values remain empty in the model. |
| `date_acquired`, trip `start_date` and `end_date` | Store the original Gregorian calendar day and a sortable UTC-noon Date. The app presents and edits local noon for that day. A null day stays null. |
| `address`, `city`, `country`, `categories` | Keep the verbatim address and ordered category array in separate legacy fields. JSON preserves duplicate entries, whitespace, Unicode, the empty array and null. Copy the original address, city and country string into the acquisition place. The country field accommodates the original country text. |
| `latitude`, `longitude` | Preserve the nullable source pair and populate the native acquisition coordinates. Missing coordinates and the known (0, 0) placeholder have no pin. (0, longitude) and (latitude, 0) remain valid. Partial and out-of-range pairs are reported with their row. The import leaves the separate origin place empty. |
| `souvenirs.images[]` | A PhotoAsset per source entry, including repeated originals. The array position gives `sortIndex`, and the first entry is primary. The source photo count distinguishes an intentionally photo-less souvenir. It displays “No photo saved” and remains editable. Each photo records its original SHA-256, oriented display dimensions, a display JPEG up to 2,048 pixels and a 320 × 320 thumbnail. |
| `trips.cover_image` | Store a dedicated display JPEG, thumbnail and original digest on Trip. Both the list and detail honor an explicit cover, including on an empty trip. Trips without a cover retain the app’s existing fallback. |
| Profiles, email, avatar data and account records | Keep these in the private original archive, including separately archived avatar bytes where present. The native shelf receives the selected trips, souvenirs, source keys and content images. Account data is outside the transfer. |

The originals remain byte-for-byte in the verified source archive. The private prepared package also keeps a content-addressed copy at `originals/<sha256>`. The receipt records its absolute location. Reconciliation decodes inline source bytes or reads the owner’s archived referenced file, compares the original bytes and SHA-256, and independently reopens the stored native JPEGs. It compares their hashes to rerendering the associated original with the same host encoder, checks dimensions and verifies order and primary flags. JPEG hashes can vary across OS encoder versions.

## Running the synthetic rehearsal

From the repository root on macOS with Xcode and Python 3.9 or newer, use a new private working directory.

```sh
umask 077
export PYTHONDONTWRITEBYTECODE=1
work=$(mktemp -d "${TMPDIR:-/tmp}/souvieshelf-legacy.XXXXXX")
Tools/LegacyImport/build.sh "$work/tool"
python3 Tools/LegacyImport/synthetic.py "$work/source"
python3 Tools/LegacyImport/prepare.py \
  --souvenirs "$work/source/souvenirs.json" --trips "$work/source/trips.json" \
  --output "$work/package"
python3 Tools/LegacyImport/rehearse.py \
  --tool "$work/tool/legacy-shelf" --package "$work/package" \
  --plan "$work/source/plan.json" --souvenirs "$work/source/souvenirs.json" \
  --trips "$work/source/trips.json" --output "$work/results"
```

1. **Fresh.** Create one empty local library per owner. Import trips first. Each trip or souvenir and its photos commit as a unit. Reopen the store and compare source and destination fields, relationships, media and any exceptions.
2. **Repeat.** Import the same package into those stores. Compare the reopened native snapshots, including UUIDs, order, primary flags and JPEG hashes.
3. **Interrupt and resume.** Start with separate empty copies. The writer pauses after an acknowledged SQLite commit. A second process kills it. Reopen the partial store, then resume in a new process. Check that existing UUIDs survived and only missing rows were inserted.
4. **Native edit and retry.** Save a changed story in each native store, retry the original package and compare the reopened results. The runner uses a direct Core Data edit. The iPhone app’s Edit Souvenir flow is also covered by the simulator checks.

The private `results/report.json` lists the explicit source and destination UUIDs, counts, skipped and unresolved rows, checkpoint and surviving edit for each shelf. Each owner folder holds per-run receipts and native snapshots, including the ordered image hashes. The runner also tries a deliberately wrong owner against each bound library. It refuses a reused output directory. A source with fewer than two importable rows cannot show a partial checkpoint. A shelf with no importable souvenirs cannot supply an edit. The report identifies these cases.

## Synthetic reference totals

| Source and isolated destination | Souvenirs | Trips | Photos | Trip links | Explicit covers | Photo-less souvenirs |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Shelf A | 3 | 2 | 3 | 2 | 2 | 1 |
| Shelf B | 2 | 1 | 2 | 1 | 0 | 1 |

The fixtures reuse a source trip ID, souvenir ID and title across owners. Their ordered photo arrays and acquisition locations differ. On the clean run Shelf A stops after three of five records and Shelf B after two of three. Resuming adds two and one respectively. An unchanged retry adds zero in both. The fault tests also cover a foreign parent, unreadable media, changed source content, a native soft deletion, and opening copies of both previous-model store configurations.

## Using a verified archive later

1. Work from the independent restored copy named in the private Prompt 0 manifest. Record its cutoff, verify its checksums and compare per-owner table counts, trip memberships and ordered original-image hashes to that manifest. Keep the source archive and profiles/avatars intact. A discrepancy goes into the private report before anyone treats the rehearsal as reconciled.
2. Verify each source owner privately through their legacy account or equivalent ownership evidence. Record the owner’s selection of a destination library independently of Apple’s invitation to the family shelf. Keep review, demo and unidentified shelves separate. For another verified owner, use an owner-only local copy and separate destination they control. Provide only that owner’s verified export through a private channel before retiring legacy access.
3. Use full-column JSON arrays for the restored `souvenirs` and `trips` tables. If media lives outside a table, supply `--references path/to/index.json` to both Python commands. The index is keyed by exact source owner UUID, then exact original reference. Each value has a relative `path` under the index directory and the verified original `sha256`. The tools read local bytes. An absent or mismatched reference preserves the row in its source scope and produces a receipt.
4. Create a private plan JSON array with one `alias`, `owner` UUID and distinct test `library` UUID per entry. Follow the same prepare and rehearse commands with these paths and a fresh destination. Retain the package, owner-bound receipts and absolute source archive and manifest paths together. Compare counts and the detailed private exceptions with the restore manifest.
5. For the UI check, use a separately identified Debug simulator app compiled with `SOUVIESHELF_LOCAL_REHEARSAL`. That build disables CloudKit mirroring. With the app stopped, copy the selected test SQLite store and sidecars, including external binary support directories, into its empty `Library/Application Support/SouvieShelf` folder. Open Trips, inspect an explicit cover and an ordered photo set, then open a photo-less souvenir, edit its story and save. Quit the app. Copy the private store files back into a separate rehearsal directory with the same test binding, retry the package and inspect `snapshot`.

A changed source row reports a conflict and preserves the existing native record. A missing asset or invalid relationship rolls back its entire new row. The original archive keeps these rows available for owner-scoped resolution. The offline tool has no live destination or sharing action. A real family transfer and verification on the invited partner’s device belong to Prompt 7.
