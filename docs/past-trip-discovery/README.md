# Find my past trips

Creating or joining Our Library offers **Find my past trips** and **Maybe later**. The same entry is available on the empty shelf and under **Library → Trips**. Choosing discovery opens Apple’s Photos permission sheet. The timeline uses dates and available places from the photos this person authorized. The year menu reaches every suggested year. Tapping a trip lets the person edit, split or dismiss it. Selecting multiple trips enables merging or bulk review.

![First use and the Photos permission sheet](onboarding.jpg)

## The review history

An iPhone 17 simulator on iOS 26.1 started with an empty SouvieShelf library. PhotoKit enumerated all 78 available photos, including the 72 generated fixtures covering 2010–2025 and six Apple simulator samples. The public screenshots show the generated fixtures. The earlier timeline images are excerpts of the running app.

![Recent years and earlier timeline excerpts](timeline.jpg)

| Suggestion | What the fixture exercises |
| --- | --- |
| Kyoto, May 14–16, 2010 | A trip in the earliest fixture year |
| Naples & Ravello, Dec 30, 2013–Jan 3, 2014 | One itinerary with two stops, five candidate photos and one dated photo without GPS |
| Ravello, June 11–14, 2021 | A separate visit to the same destination years later |
| Santa Fe, Sept 6, 2025 | Three separated photo times supported a one-day trip |

Routine photos in New York and later in Denver, a ceramic octopus photographed at home after returning, and a lone London airport photo remained outside these itineraries. Discovery does not change a souvenir’s acquisition date or its “Got it in” place.

## What the partner receives

Review starts with zero photos selected for each trip. Before the final button, all suggestions, proposed edits and photo selections are private. A new saved trip carries its approved title, destination and dates. Choosing a match on the existing shelf preserves that trip’s details and adds the explicitly selected images. Each image is stored with its own viewable JPEG and thumbnail so a partner can open it independently.

![Choose two images, review the trips, and open the resulting partner trip](approval-and-partner.jpg)

| Trip on the partner’s shelf | Dates | Trip photos | Souvenirs |
| --- | --- | ---: | ---: |
| Kyoto, Japan | May 14–16, 2010 | 0 | 0 |
| Naples & Ravello, Italy | Dec 30, 2013–Jan 3, 2014 | 2 | 0 |
| Ravello, Italy | June 11–14, 2021 | 0 | 0 |

The two images were the coast and a ceramic lemon plate. The other three photos from that itinerary, other suggestions, the permission choice, Photos identifiers, scan checkpoint and private decisions stayed on the owner simulator. Inspection of both stored display images and thumbnails found no source GPS or capture-date EXIF. The saved graph had three trips, two trip context photos, zero souvenir photo records and zero souvenirs eligible for pins.

![Partner trip list, openable image, and trip saved without images](shared-shelf.jpg)

The second iPhone 17 simulator used an independent app sandbox. Core Data copied the owner's **complete** synthetic shelf store into its Shared store. It opened the three trips and the selected photo without permission to read the owner’s Photos library. This verifies the participant’s screen and stored graph offline. Live invitation, two-account delivery after reconnecting, and retrieval of an off-device iCloud Photos original remain physical-device checks for Prompt 6.

## Reproduce the Photos walkthrough

1. Make a disposable iPhone simulator, then build the Debug app from this branch. For the offline rehearsal, add `SOUVIESHELF_LOCAL_REHEARSAL` to the simulator target’s active compilation conditions and use a separate bundle identifier. This uses local SQLite stores and permits creating a synthetic Our Library.
2. On macOS, run `xcrun swift SouvieShelfTests/Fixtures/Discovery/make-history.swift /tmp/souvieshelf-review-photos` from the repo with a new or empty output directory. Import the generated JPEGs with `xcrun simctl addmedia <simulator-id> /tmp/souvieshelf-review-photos/*.jpg`.
3. Create Our Library. Choose **Maybe later**, relaunch, then open **Find my past trips**. Grant full or limited access and review the year sections. Opening **Add** still offers the ordinary system picker.
4. Save the 2021 Ravello trip with zero photos. Select Naples & Ravello and Kyoto together, review the five photos in the older Italian trip and choose any two. Check the selection counts, then tap **Add selected trips to Our Library**. Return through **Library → Trips**. Each saved trip also offers **Find photos on this iPhone**.
5. In a local rehearsal build only, the launch argument `-PaceDiscoveryRehearsal` slows the small fixture to four assets per batch for interruption testing. Ordinary builds enumerate 256 at a time and also commit at year boundaries.

## Permission and interruption checks

On the owner simulator, **Maybe later** returned to the empty Library. The next launch kept that choice, and discovery remained available from the shelf. A limited grant exposed two photos. Full access through Apple’s permission sheet exposed all 78. Returning to limited reduced the index to the two permitted photos and opened Apple’s **Manage selected photos** interface on request. Removing one of those photos in the system picker reduced the checked count from two to one. Accepted trips stayed saved. After dismissing Santa Fe and rescanning, that suggestion stayed dismissed.

![Limited access, the native selection manager and manual fallback](photos-access.jpg)

After declining discovery permission, the manual trip form and ordinary souvenir picker both opened. The private scan had zero remaining pages, while the approved trips and the private decision journal were retained.

During the deliberately paced run, the app process was terminated after 32 of 78 photos. Relaunch finished all 78. The contents and modification time of the first committed page were identical, confirming that the app resumed that scan.

## Model and performance verification

The generic simulator build succeeded. All **84 unit tests** passed on iPhone 17, iOS 26.1. The suite exercises full and limited scopes, changes at an unchanged asset count, interruptions, edit/split/merge/dismiss decisions, repeated saves, rollback when a selected photo is unavailable, matching existing partner and imported trips, and retrying owner attachments. Four SQLite migrations preserve existing trips in the Private and Shared configurations from both the OnePhoto model and the importer’s LegacyImport model. The latter is preserved from the importer branch. [Importer draft](https://github.com/jonmgalante/souvieshelf/pull/4)

An independent benchmark streamed 100,000 synthetic metadata records over 16 years through the same checkpoint and recognition code, with the bundled offline place index. On the iPhone 17 simulator one measured run of the 84-test suite produced the first trip in **0.009 seconds**, finished in **10.276 seconds**, and reached **58.1 MiB** sampled physical footprint from **54.3 MiB** at the start. The OS reported a 282 MiB resident high-water mark for the entire test process across the suite. The 58.1 MiB figure samples the benchmark at each batch boundary. These timings cover metadata processing. The PhotoKit permission, real JPEG decoding, and independent display checks used the 78-photo simulator run above.

## Offline place data

The bundled 172,190-place index is derived from GeoNames cities1000. The generator keeps populated places, rounds coordinates to five decimal places, and indexes city name, country and IANA time zone in SQLite. All lookups run on the iPhone. The reproducible conversion is in `SouvieShelfTests/Fixtures/Discovery/build-gazetteer.py`. [GeoNames data](https://www.geonames.org/export/) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)
