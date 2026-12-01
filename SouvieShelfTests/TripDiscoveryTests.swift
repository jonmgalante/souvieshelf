import CoreData
import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

@testable import SouvieShelf

final class TripDiscoveryTests: XCTestCase {
    @MainActor func testSharedTripPhotoLabelsUsePositionsAndExistingCaptions() throws {
        let persistence = try PersistenceController.inMemory()
        let entity = try XCTUnwrap(persistence.container.managedObjectModel.entitiesByName["TripContextPhoto"])
        let first = TripContextPhoto(entity: entity, insertInto: nil)
        let second = TripContextPhoto(entity: entity, insertInto: nil)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { renderer in
            renderer.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        let pixels = try XCTUnwrap(image.cgImage)
        func jpeg(_ properties: [CFString: Any]) throws -> Data {
            let data = NSMutableData()
            let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, pixels, properties as CFDictionary)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return data as Data
        }

        first.displayImageData = try jpeg([kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFArtist: "Photographer"]])
        second.displayImageData = try jpeg([:])
        XCTAssertEqual(first.tripPhotoLabel(position: 1, total: 2), "Trip photo 1 of 2")
        XCTAssertEqual(second.tripPhotoLabel(position: 2, total: 2), "Trip photo 2 of 2")

        first.displayImageData = try jpeg([kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "  Our first ferry  "]])
        XCTAssertEqual(first.tripPhotoLabel(position: 1, total: 2), "Trip photo 1 of 2, Our first ferry")
        second.displayImageData = try jpeg([kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCCaptionAbstract: "  "]])
        second.thumbnailData = try jpeg([kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFImageDescription: "The lemon plate"]])
        XCTAssertEqual(second.tripPhotoLabel(position: 2, total: 3), "Trip photo 2 of 3, The lemon plate")
    }

    func testBuiltAppUsesExplicitLimitedPhotoManagement() {
        XCTAssertEqual(
            Bundle.main.object(forInfoDictionaryKey: "PHPhotoLibraryPreventAutomaticLimitedAccessAlert")
                as? Bool, true)
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryUsageDescription") as? String)
    }

    private let naples = DiscoveryCoordinate(latitude: 40.85216, longitude: 14.26811)
    private let ravello = DiscoveryCoordinate(latitude: 40.64932, longitude: 14.61167)
    private let home = DiscoveryCoordinate(latitude: 40.7128, longitude: -74.006)
    private let denver = DiscoveryCoordinate(latitude: 39.7392, longitude: -104.9903)
    private let kyoto = DiscoveryCoordinate(latitude: 35.0116, longitude: 135.7681)

    private func temporary() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }
    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    private func asset(_ id: String, _ when: String, _ point: DiscoveryCoordinate?) -> DiscoveryAsset {
        .init(id: id, date: date(when), point: point)
    }
    private var italy: [DiscoveryAsset] {
        [
            asset("a", "2013-12-30T14:00:00Z", naples), asset("b", "2013-12-31T15:00:00Z", naples),
            asset("no-gps", "2014-01-01T13:00:00Z", nil), asset("c", "2014-01-02T14:00:00Z", ravello),
            asset("d", "2014-01-03T15:00:00Z", ravello),
        ]
    }
    private var later: [DiscoveryAsset] {
        [asset("e", "2021-06-11T09:00:00Z", ravello), asset("f", "2021-06-14T16:00:00Z", ravello)]
    }

    @MainActor func testOverlappingTripsRequireOneSpecificStopToPreselect() throws {
        let persistence = try PersistenceController.inMemory()
        let entity = try XCTUnwrap(persistence.container.managedObjectModel.entitiesByName["Trip"])
        func shelfTrip(_ city: String) throws -> ShelfTripMatch {
            let trip = Trip(entity: entity, insertInto: nil)
            trip.id = UUID()
            trip.title = city
            trip.destinationSummary = city + ", Italy"
            trip.startCalendarDay = "2021-04-01"
            trip.endCalendarDay = "2021-04-30"
            return try XCTUnwrap(ShelfTripMatch(trip))
        }
        let rome = try shelfTrip("Rome"), milan = try shelfTrip("Milan")
        let day = try XCTUnwrap(rome.start)
        func suggestion(_ names: [String]) -> TripSuggestion {
            let stops = names.map { TripPlace(name: $0, country: "Italy", point: naples, timeZone: "Europe/Rome") }
            return TripSuggestion(id: "italy", title: "Italy", destination: "Italy", start: day, end: day + 2,
                                  stops: stops, count: 2, withoutLocation: 0, previews: [], sources: [])
        }
        for shelf in [[rome, milan], [milan, rome]] {
            XCTAssertEqual(DiscoveryTripTarget.suggested(for: suggestion(["Naples"]), among: shelf), .choose)
            XCTAssertEqual(DiscoveryTripTarget.suggested(for: suggestion(["Italy"]), among: shelf), .choose)
            XCTAssertEqual(DiscoveryTripTarget.suggested(for: suggestion(["Rome"]), among: shelf), .existing(rome.id))
            XCTAssertEqual(DiscoveryTripTarget.suggested(for: suggestion(["Rome", "Milan"]), among: shelf), .choose)
            var outside = suggestion(["Milan"])
            outside.end = day - 1
            outside.start = day - 2
            XCTAssertEqual(DiscoveryTripTarget.suggested(for: outside, among: shelf), .newTrip)
        }
        XCTAssertEqual(DiscoveryTripTarget.suggested(for: suggestion(["Naples"]), among: [rome]), .choose)
        let otherRome = try shelfTrip("Rome")
        XCTAssertEqual(DiscoveryTripTarget.suggested(for: suggestion(["Rome"]), among: [rome, otherRome]), .choose)
    }

    @MainActor func testLaterScanPageProposesExtensionOfApprovedTripUntilReviewed() async throws {
        let root = try temporary()
        let index = TripDiscoveryIndex(root: root)
        let snapshot = PhotoInventory(access: .full, revision: Data([1]), count: italy.count)
        _ = try await index.prepare(snapshot)
        let partial = try await index.append(Array(italy.prefix(2)), at: 0, inventory: snapshot)
        let early = try XCTUnwrap(partial.suggestions.first)
        XCTAssertEqual(early.title, "Naples")
        XCTAssertLessThan(partial.consumed, partial.total)

        let persistence = try PersistenceController.inMemory()
        try persistence.seedLibrary(title: "Our Library", scope: .sharedLibrary)
        let backend = PersistenceBackedAppBackend(persistenceController: persistence,
                                                  iCloudStatusProvider: FixedICloudStatusProvider(fixedStatus: .unavailable))
        let active = await backend.libraryContext(in: .sharedLibrary)
        let library = try XCTUnwrap(active)
        let (tripID, firstIDs) = try await index.reservation(for: early.id, existing: nil, assetIDs: ["a"])
        func photo(_ id: UUID, _ value: UInt8) throws -> ApprovedTripPhoto {
            let file = root.appendingPathComponent(id.uuidString)
            try Data([value]).write(to: file)
            return ApprovedTripPhoto(id: id, displayURL: file, thumbnailURL: file)
        }
        func assertShelf(end: String, photos: Set<UUID>, line: UInt = #line) async throws {
            try await persistence.performBackgroundTask { context in
                let records = try context.fetch(Trip.fetchRequest())
                XCTAssertEqual(records.count, 1, line: line)
                let trip = try XCTUnwrap(records.first)
                XCTAssertEqual(trip.id, tripID, line: line)
                XCTAssertEqual(trip.title, "Naples", line: line)
                XCTAssertEqual(trip.startCalendarDay, "2013-12-30", line: line)
                XCTAssertEqual(trip.endCalendarDay, end, line: line)
                XCTAssertEqual(Set((trip.contextPhotos as? Set<TripContextPhoto> ?? []).compactMap(\.id)), photos, line: line)
            }
        }
        let firstPhoto = try photo(XCTUnwrap(firstIDs["a"]), 1)
        let initial = ApprovedTrip(id: tripID, useExisting: false, title: early.title, destination: early.destination,
                                   start: early.start, end: early.end, photos: [firstPhoto])
        let firstReview = try await backend.reviewDiscoveredTrips([initial], in: library)
        _ = try await backend.saveDiscoveredTrip(initial, in: library, reviewed: firstReview[0])
        let accepted = try await index.replace([early], with: [], acceptedTripID: tripID)
        XCTAssertTrue(accepted.suggestions.isEmpty)
        let complete = try await index.append(Array(italy.dropFirst(2)), at: 2, inventory: snapshot)
        XCTAssertEqual(complete.suggestions.count, 1)
        let update = try XCTUnwrap(complete.suggestions.first)
        XCTAssertEqual(update.title, "Naples & Ravello")
        XCTAssertEqual(update.extensionTripID, tripID)
        XCTAssertEqual(complete.draftSelections[update.id] ?? [], [])
        let reopened = TripDiscoveryIndex(root: root)
        let resumed = try await reopened.prepare(snapshot)
        XCTAssertEqual(resumed.suggestions, [update])
        let (_, laterIDs) = try await reopened.reservation(for: update.id, existing: tripID, assetIDs: ["a", "d"])
        let lastPhoto = try photo(XCTUnwrap(laterIDs["d"]), 2)
        let extensionInput = ApprovedTrip(id: tripID, useExisting: true, title: update.title, destination: update.destination,
                                          start: update.start, end: update.end, photos: [firstPhoto, lastPhoto], extendsDates: true)
        let review = try await backend.reviewDiscoveredTrips([extensionInput], in: library)
        XCTAssertEqual(review[0].addedPhotos, 1)
        XCTAssertEqual(review[0].extendedDates, update.start...update.end)
        try await assertShelf(end: "2013-12-31", photos: [firstPhoto.id])
        let stale = DiscoveredTripChange(title: "Naples", createdTrip: false, addedPhotos: 1)
        do {
            _ = try await backend.saveDiscoveredTrip(extensionInput, in: library, reviewed: stale)
            XCTFail("A review that authorized photos only must not change dates")
        } catch DiscoveryError.shelfChanged {}
        let saved = try await backend.saveDiscoveredTrip(extensionInput, in: library, reviewed: review[0])
        XCTAssertEqual(saved, review[0])
        // Retry the shared transaction before the private acknowledgment reaches disk.
        let replay = try await backend.saveDiscoveredTrip(extensionInput, in: library, reviewed: review[0])
        XCTAssertNil(replay.extendedDates)
        XCTAssertEqual(replay.addedPhotos, 0)
        _ = try await reopened.replace([update], with: [], acceptedTripID: tripID)
        let relaunched = TripDiscoveryIndex(root: root)
        let changed = PhotoInventory(access: .full, revision: Data([2]), count: italy.count)
        _ = try await relaunched.prepare(changed)
        let final = try await relaunched.append(italy, at: 0, inventory: changed)
        XCTAssertTrue(final.suggestions.isEmpty)
        try await assertShelf(end: "2014-01-03", photos: [firstPhoto.id, lastPhoto.id])
    }

    func testRenamedDraftRestoresOnlyChosenPhotosStillAccessible() async throws {
        let root = try temporary()
        let index = TripDiscoveryIndex(root: root)
        let full = PhotoInventory(access: .full, revision: Data([1]), count: 5)
        _ = try await index.prepare(full)
        let scan = try await index.append(italy, at: 0, inventory: full)
        let original = try XCTUnwrap(scan.suggestions.first)
        var draft = original
        draft.title = "Our New Year"
        let kept: Set<String> = ["b", "no-gps"]
        _ = try await index.replace([original], with: [draft], keeping: [draft.id: kept])
        let journal = try String(contentsOf: root.appendingPathComponent("decisions.json"), encoding: .utf8)
        XCTAssertFalse(journal.contains("no-gps"))
        let relaunched = TripDiscoveryIndex(root: root)
        let reopened = try await relaunched.prepare(full)
        XCTAssertEqual(reopened.suggestions.map(\.title), ["Our New Year"])
        XCTAssertEqual(reopened.draftSelections[draft.id], kept)

        let allowed = italy.filter { $0.id != "b" }
        let limited = PhotoInventory(access: .limited, revision: Data([2]), count: allowed.count)
        let cleared = try await relaunched.prepare(limited)
        XCTAssertTrue(cleared.draftSelections.isEmpty)
        let firstPage = try await relaunched.append(Array(allowed.prefix(2)), at: 0, inventory: limited)
        XCTAssertFalse(firstPage.draftSelections[draft.id]?.contains("b") ?? false)
        let restricted = try await relaunched.append(Array(allowed.dropFirst(2)), at: 2, inventory: limited)
        XCTAssertEqual(restricted.suggestions.first?.count, 4)
        XCTAssertEqual(restricted.draftSelections[draft.id], ["no-gps"])
        let nextLaunch = try await TripDiscoveryIndex(root: root).prepare(limited)
        XCTAssertEqual(nextLaunch.draftSelections, restricted.draftSelections)
    }

    func testPageArrivingDuringApprovalKeepsTheReviewedBoundaryAndChosenTarget() async throws {
        let root = try temporary()
        let index = TripDiscoveryIndex(root: root)
        let inventory = PhotoInventory(access: .full, revision: Data([1]), count: 5)
        _ = try await index.prepare(inventory)
        let partial = try await index.append(Array(italy.prefix(2)), at: 0, inventory: inventory)
        let reviewed = try XCTUnwrap(partial.suggestions.first)
        let candidateID = try await index.reservation(for: reviewed.id, existing: nil, assetIDs: []).0
        let existing = UUID()
        _ = try await index.reservation(for: reviewed.id, existing: existing, assetIDs: [])
        _ = try await index.append(Array(italy.dropFirst(2)), at: 2, inventory: inventory)
        let accepted = try await index.replace([reviewed], with: [], acceptedTripID: existing)
        let update = try XCTUnwrap(accepted.suggestions.first)
        XCTAssertEqual(update.extensionTripID, existing)
        XCTAssertNotEqual(update.extensionTripID, candidateID)
        XCTAssertGreaterThan(update.end, reviewed.end)
        let target = DiscoveryTripTarget.suggested(for: update, among: [])
        XCTAssertEqual(target, .existing(existing))
        let dismissed = try await index.replace([update], with: [])
        XCTAssertTrue(dismissed.suggestions.isEmpty)
    }

    func testPreexistingDecisionJournalRecoversOnlyAnActualSavedTrip() async throws {
        let root = try temporary()
        let index = TripDiscoveryIndex(root: root)
        let inventory = PhotoInventory(access: .full, revision: Data([1]), count: 5)
        _ = try await index.prepare(inventory)
        let partial = try await index.append(Array(italy.prefix(2)), at: 0, inventory: inventory)
        let early = try XCTUnwrap(partial.suggestions.first)
        let reserved = try await index.reservation(for: early.id, existing: nil, assetIDs: []).0
        // This is the format written by the previous build, including after a dismissed preview.
        _ = try await index.replace([early], with: [])
        let reopened = TripDiscoveryIndex(root: root)
        _ = try await reopened.prepare(inventory)
        let hidden = try await reopened.append(Array(italy.dropFirst(2)), at: 2, inventory: inventory)
        XCTAssertTrue(hidden.suggestions.isEmpty)
        let dismissedPreview = try await reopened.recoverAcceptedTrips(on: [UUID()])
        XCTAssertNil(dismissedPreview)
        let saved = try await reopened.recoverAcceptedTrips(on: [reserved])
        XCTAssertEqual(saved?.suggestions.first?.extensionTripID, reserved)
        let again = try await reopened.recoverAcceptedTrips(on: [reserved])
        XCTAssertNil(again)
    }
    func testAllYearsStableDecisionsPermissionChangesAndCheckpoint() async throws {
        let root = try temporary()
        let inventory = PhotoInventory(access: .full, revision: Data([1]), count: 7)
        let first = TripDiscoveryIndex(root: root)
        _ = try await first.prepare(inventory)
        let early = try await first.append(italy, at: 0, inventory: inventory)
        XCTAssertEqual(early.consumed, 5)
        let crossing = try XCTUnwrap(early.suggestions.first)
        XCTAssertEqual(crossing.title, "Naples & Ravello")
        XCTAssertEqual(crossing.count, 5)
        XCTAssertEqual(crossing.withoutLocation, 1)
        XCTAssertEqual(TripDay.year(crossing.start), 2013)
        XCTAssertEqual(TripDay.year(crossing.end), 2014)
        let reopened = TripDiscoveryIndex(root: root)
        let resumed = try await reopened.prepare(inventory)
        XCTAssertEqual(resumed.consumed, 5)
        let complete = try await reopened.append(later, at: 5, inventory: inventory)
        XCTAssertEqual(complete.suggestions.count, 2)
        let reserved = try await reopened.reservation(for: crossing.id, existing: nil, assetIDs: ["a"])
        let again = try await reopened.reservation(for: crossing.id, existing: nil, assetIDs: ["a"])
        let matchedID = UUID()
        _ = try await reopened.reservation(for: crossing.id, existing: matchedID, assetIDs: ["a"])
        let newAfterMatch = try await reopened.reservation(for: crossing.id, existing: nil, assetIDs: ["a"])
        XCTAssertEqual(newAfterMatch.0, reserved.0)
        XCTAssertEqual(reserved.0, again.0)
        XCTAssertEqual(reserved.1, again.1)
        let retained = try await reopened.replace([crossing], with: [])
        XCTAssertEqual(retained.suggestions.map(\.title), ["Ravello"])
        let limited = PhotoInventory(access: .limited, revision: Data([2]), count: 2)
        let reset = try await reopened.prepare(limited)
        XCTAssertTrue(reset.suggestions.isEmpty)
        let smaller = try await reopened.append(later, at: 0, inventory: limited)
        XCTAssertEqual(smaller.suggestions.count, 1)
        let stale = try await reopened.assets(for: crossing)
        XCTAssertTrue(stale.isEmpty)
        _ = try await reopened.prepare(inventory)
        let rescanned = try await reopened.append(italy + later, at: 0, inventory: inventory)
        XCTAssertEqual(rescanned.suggestions.map(\.title), ["Ravello"])
        try await reopened.purgeMetadata()
        let privateFiles = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertEqual(privateFiles, ["decisions.json"])
        let journal = try String(contentsOf: root.appendingPathComponent("decisions.json"))
        XCTAssertFalse(journal.contains("no-gps"))
    }

    func testEditsSplitMergeDismissAndManualSurviveRescan() async throws {
        let root = try temporary()
        let index = TripDiscoveryIndex(root: root)
        let snapshot = PhotoInventory(access: .limited, revision: Data([1]), count: italy.count)
        _ = try await index.prepare(snapshot)
        let first = try await index.append(italy, at: 0, inventory: snapshot)
        let original = try XCTUnwrap(first.suggestions.first)
        var left = original
        var right = original
        left.id = "split-left"
        left.title = "Harbour"
        left.end = original.start + 1
        right.id = "split-right"
        right.title = "Terraces"
        right.start = original.start + 2
        let split = try await index.replace([original], with: [left, right])
        XCTAssertEqual(split.suggestions.map(\.count), [3, 2])
        let resumed = TripDiscoveryIndex(root: root)
        let opened = try await resumed.prepare(snapshot)
        XCTAssertEqual(opened.suggestions.map(\.title), ["Terraces", "Harbour"])
        var merged = original
        merged.id = "merged"
        merged.title = "Our New Year"
        let mergedView = try await resumed.replace([left, right], with: [merged])
        XCTAssertEqual(mergedView.suggestions.map(\.title), ["Our New Year"])
        _ = try await resumed.replace([merged], with: [])
        var manual = original
        manual.id = "manual"
        manual.title = "A missed trip"
        manual.sources = []
        manual.stops = []
        _ = try await resumed.replace([], with: [manual])
        try await resumed.purgeMetadata()
        let after = try await resumed.progress()
        XCTAssertEqual(after.suggestions.map(\.title), ["A missed trip"])
        XCTAssertEqual(after.suggestions.first?.previews, [])
    }

    func testRoutineMovesUnlocatedContextWeakAirportAndStrongDayTrip() {
        let gazetteer = OfflineTripPlaces()
        var evidence = TripEvidence()
        func add(_ a: DiscoveryAsset) { evidence.add(a, place: a.point.map { gazetteer.place(at: $0) }) }
        for (center, p) in [(date("2013-12-18T12:00:00Z"), home), (date("2021-06-20T12:00:00Z"), denver)] {
            for day in [-50, -40, -30, -20, -10, 8, 20, 30, 40, 50] {
                add(.init(id: "home\(day)", date: center.addingTimeInterval(Double(day) * 86400), point: p))
            }
        }
        for a in italy + later { add(a) }
        add(asset("after-return", "2014-01-12T15:00:00Z", home))
        add(asset("airport", "2016-04-15T14:00:00Z", .init(latitude: 51.47, longitude: -0.4543)))
        for h in [3, 6, 9] { add(asset("day\(h)", String(format: "2025-09-06T%02d:00:00Z", h), kyoto)) }
        add(.init(id: "undated", date: nil, point: naples))
        let trips = evidence.suggestions()
        XCTAssertEqual(trips.count, 3)
        XCTAssertEqual(trips.filter { $0.stops.contains(where: { $0.country == "Italy" }) }.count, 2)
        XCTAssertFalse(trips.flatMap(\.previews).contains("airport"))
        XCTAssertFalse(trips.flatMap(\.previews).contains("after-return"))
        XCTAssertEqual(trips.first?.start, trips.first?.end)
        let midnight = date("2021-06-11T23:30:00Z")
        XCTAssertEqual(
            TripDay.number(midnight, at: ravello, zone: "Europe/Rome"), TripDay.number(midnight, at: nil) + 1)
    }

    @MainActor func testApprovedGraphBothScopesRepeatedWritesAndOwnerShareRetry() async throws {
        let persistence = try PersistenceController.inMemory()
        let backend = PersistenceBackedAppBackend(
            persistenceController: persistence,
            iCloudStatusProvider: FixedICloudStatusProvider(fixedStatus: .unavailable))
        let root = try temporary()
        let jpeg = root.appendingPathComponent("chosen.jpg")
        try Data([0xff, 0xd8, 0xff, 0xd9]).write(to: jpeg)
        let photo = ApprovedTripPhoto(id: UUID(), displayURL: jpeg, thumbnailURL: jpeg)
        let privateID = UUID()
        for scope in [StoreScope.privateLibrary, .sharedLibrary] {
            try persistence.seedLibrary(title: "Our Library", scope: scope)
            let active = await backend.libraryContext(in: scope)
            let library = try XCTUnwrap(active)
            let id = scope == .privateLibrary ? privateID : UUID()
            let bare = ApprovedTrip(
                id: id, useExisting: false, title: "Ravello", destination: "Ravello, Italy", start: 18000,
                end: 18002, photos: [])
            let beforeCreate = try await backend.reviewDiscoveredTrips([bare], in: library)
            XCTAssertEqual(beforeCreate, [.init(title: "Ravello", createdTrip: true, addedPhotos: 0)])
            let created = try await backend.saveDiscoveredTrip(bare, in: library)
            XCTAssertEqual(created, beforeCreate.first)
            let request = Trip.fetchRequest()
            request.affectedStores = [try persistence.persistentStore(for: scope)]
            XCTAssertEqual(try persistence.viewContext.fetch(request).count, 1)
            let approved = ApprovedTrip(
                id: id, useExisting: true, title: "Would overwrite", destination: "Other", start: 1, end: 2,
                photos: [photo])
            let preview = try await backend.reviewDiscoveredTrips([approved, approved], in: library)
            XCTAssertEqual(preview.map(\.addedPhotos), [1, 0])
            XCTAssertEqual(preview.first?.action, "Add 1 photo to Ravello")
            do {
                _ = try await backend.saveDiscoveredTrip(approved, in: library, reviewed: preview[1])
                XCTFail("A no-change confirmation must never add a new photo")
            } catch DiscoveryError.shelfChanged { }
            async let one = backend.saveDiscoveredTrip(approved, in: library)
            async let two = backend.saveDiscoveredTrip(approved, in: library)
            let receipts = try await [one, two].sorted { $0.addedPhotos > $1.addedPhotos }
            XCTAssertEqual(receipts, preview)
            // Another phone has a different local asset and shelf reservation for the same image.
            let replay = ApprovedTrip(id: id, useExisting: true, title: "Earlier suggestion", destination: "Other",
                                      start: 1, end: 2, photos: [.init(id: UUID(), displayURL: jpeg, thumbnailURL: jpeg)])
            let duplicate = try await backend.reviewDiscoveredTrips([replay], in: library)
            XCTAssertEqual(duplicate.first?.action, "Already in Our Library")
            let actual = try await backend.saveDiscoveredTrip(replay, in: library)
            XCTAssertEqual(actual, duplicate.first)
            XCTAssertEqual(actual.receipt, "Ravello is already in Our Library.")
            let result = try await persistence.performBackgroundTask { context -> [String] in
                let record = try XCTUnwrap(context.fetch(request).first)
                let images = (record.contextPhotos as? Set<TripContextPhoto>) ?? []
                XCTAssertEqual(images.count, 1)
                XCTAssertEqual(images.first?.displayImageData, try Data(contentsOf: jpeg))
                XCTAssertEqual(record.title, "Ravello")
                XCTAssertEqual(record.destinationSummary, "Ravello, Italy")
                XCTAssertEqual(try context.count(for: Souvenir.fetchRequest()), 0)
                XCTAssertEqual(try context.count(for: PhotoAsset.fetchRequest()), 0)
                return Array(images.first!.entity.attributesByName.keys).sorted()
            }
            XCTAssertEqual(
                result,
                ["createdAt", "displayImageData", "id", "needsDiscoveryShareAttachment", "thumbnailData"])
            if scope == .privateLibrary {
                do {
                    try await backend.attachPendingDiscovery(in: library.libraryID) { ids in
                        XCTAssertEqual(ids.count, 2)
                        throw URLError(.notConnectedToInternet)
                    }
                    XCTFail("Expected an interrupted attachment")
                } catch let e as URLError { XCTAssertEqual(e.code, .notConnectedToInternet) }
                try await backend.attachPendingDiscovery(in: library.libraryID) { ids in
                    XCTAssertEqual(Set(ids.map { $0.entity.name! }), ["Trip", "TripContextPhoto"])
                }
                try await backend.attachPendingDiscovery(in: library.libraryID) { _ in
                    XCTFail("Already attached")
                }
            }
        }
    }

    func testPrivateAndSharedMigrationFromNativeAndImporterVersions() throws {
        let root = try temporary()
        let modelURL = try XCTUnwrap(Bundle.main.url(forResource: "SouvieShelfModel", withExtension: "momd"))
        let current = try XCTUnwrap(NSManagedObjectModel(contentsOf: modelURL))
        for version in ["OnePhoto", "LegacyImport"] {
            for scope in ["Private", "Shared"] {
                let url = root.appendingPathComponent(version + scope + ".sqlite")
                let id = UUID()
                try autoreleasepool {
                    let old = try XCTUnwrap(
                        NSManagedObjectModel(contentsOf: modelURL.appendingPathComponent(version + ".mom")))
                    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: old)
                    let store = try coordinator.addPersistentStore(type: .sqlite, configuration: scope, at: url)
                    let context = NSManagedObjectContext(.privateQueue)
                    context.persistentStoreCoordinator = coordinator
                    try context.performAndWait {
                        let lib = NSManagedObject(entity: old.entitiesByName["Library"]!, insertInto: context)
                        lib.setValue(UUID(), forKey: "id")
                        let trip = NSManagedObject(entity: old.entitiesByName["Trip"]!, insertInto: context)
                        trip.setValue(id, forKey: "id")
                        trip.setValue("Existing trip", forKey: "title")
                        trip.setValue(lib, forKey: "library")
                        if version == "LegacyImport" {
                            trip.setValue("2014-01-01", forKey: "startCalendarDay")
                            trip.setValue(id, forKey: "legacyRecordID")
                        }
                        try context.save()
                    }
                    try coordinator.remove(store)
                }
                let coordinator = NSPersistentStoreCoordinator(managedObjectModel: current)
                let store = try coordinator.addPersistentStore(
                    type: .sqlite, configuration: scope, at: url,
                    options: [
                        NSMigratePersistentStoresAutomaticallyOption: true,
                        NSInferMappingModelAutomaticallyOption: true,
                    ])
                let context = NSManagedObjectContext(.privateQueue)
                context.persistentStoreCoordinator = coordinator
                try context.performAndWait {
                    let trip = try XCTUnwrap(context.fetch(Trip.fetchRequest()).first)
                    XCTAssertEqual(trip.id, id)
                    XCTAssertEqual(trip.title, "Existing trip")
                    XCTAssertEqual(try context.count(for: TripContextPhoto.fetchRequest()), 0)
                    if version == "LegacyImport" {
                        XCTAssertEqual(trip.legacyRecordID, id)
                        XCTAssertEqual(trip.startCalendarDay, "2014-01-01")
                    }
                }
                try coordinator.remove(store)
            }
        }
    }

    @MainActor func testMatchImportedPartnerTripAndRollbackMissingContribution() async throws {
        let persistence = try PersistenceController.inMemory()
        try persistence.seedLibrary(title: "Our Library", scope: .sharedLibrary)
        let repository = PersistenceBackedAppBackend(
            persistenceController: persistence,
            iCloudStatusProvider: FixedICloudStatusProvider(fixedStatus: .unavailable))
        let found = await repository.libraryContext(in: .sharedLibrary)
        let library = try XCTUnwrap(found)
        let context = persistence.viewContext
        let existing = try XCTUnwrap(context.fetch(Library.fetchRequest()).first)
        let store = try persistence.persistentStore(for: .sharedLibrary)
        let trip = Trip(
            entity: try XCTUnwrap(NSEntityDescription.entity(forEntityName: "Trip", in: context)),
            insertInto: context)
        context.assign(trip, to: store)
        trip.id = UUID()
        trip.title = "New Year in Italy"
        trip.destinationSummary = "Ravello"
        trip.library = existing
        trip.legacyRecordID = UUID()
        trip.startCalendarDay = "2013-12-30"
        trip.endCalendarDay = "2014-01-03"
        let souvenir = Souvenir(
            entity: try XCTUnwrap(NSEntityDescription.entity(forEntityName: "Souvenir", in: context)),
            insertInto: context)
        context.assign(souvenir, to: store)
        let acquisition = date("2014-01-02T12:00:00Z")
        souvenir.id = UUID()
        souvenir.library = existing
        souvenir.title = "Octopus photographed back home"
        souvenir.acquiredDate = acquisition
        souvenir.gotItInCity = "Ravello"
        souvenir.gotItInLatitude = ravello.latitude
        try context.save()
        let match = try XCTUnwrap(ShelfTripMatch(trip))
        var evidence = TripEvidence()
        let places = OfflineTripPlaces()
        for a in italy + later { evidence.add(a, place: a.point.map { places.place(at: $0) }) }
        let cards = evidence.suggestions()
        XCTAssertEqual(cards.filter(match.matches).map(\.title), ["Naples & Ravello"])
        let missing = try temporary().appendingPathComponent("unavailable.jpg")
        let bad = ApprovedTrip(
            id: UUID(), useExisting: false, title: "Incomplete", destination: "Italy", start: 1, end: 2,
            photos: [ApprovedTripPhoto(id: UUID(), displayURL: missing, thumbnailURL: missing)])
        do {
            try await repository.saveDiscoveredTrip(bad, in: library)
            XCTFail("Expected missing file")
        } catch {}
        XCTAssertEqual(try context.count(for: Trip.fetchRequest()), 1)
        XCTAssertEqual(try context.count(for: TripContextPhoto.fetchRequest()), 0)
        context.refresh(souvenir, mergeChanges: false)
        XCTAssertEqual(souvenir.acquiredDate, acquisition)
        XCTAssertEqual(souvenir.gotItInCity, "Ravello")
        XCTAssertEqual(souvenir.gotItInLatitude, ravello.latitude)
        XCTAssertNil(souvenir.trip)
    }

    private func processFootprint() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let capacity = Int(count)
        let status = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return status == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    func testLargeMetadataHistory() async throws {
        let root = try temporary()
        let index = TripDiscoveryIndex(root: root)
        let size = 100_000
        let inventory = PhotoInventory(access: .full, revision: Data([7]), count: size)
        let begin = ProcessInfo.processInfo.systemUptime
        let epoch = date("2010-01-01T00:00:00Z")
        _ = try await index.prepare(inventory)
        let baseline = processFootprint()
        var peak = baseline
        var first: Double?
        var final = 0
        for start in stride(from: 0, to: size, by: 256) {
            let batch = (start..<min(start + 256, size)).map { i -> DiscoveryAsset in
                let day = Double(i) * 5844 / Double(size)
                let point = Int(day) % 600 < 3 ? kyoto : home
                return .init(id: "large-\(i)", date: epoch.addingTimeInterval(day * 86400), point: point)
            }
            let result = try await index.append(batch, at: start, inventory: inventory)
            if first == nil,
                result.suggestions.contains(where: { $0.stops.contains(where: { $0.country == "Japan" }) })
            {
                first = ProcessInfo.processInfo.systemUptime - begin
            }
            final = result.consumed
            peak = max(peak, processFootprint())
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print(
            String(
                format:
                    "DISCOVERY_BENCHMARK count=%d first=%.3fs complete=%.3fs rssHighWater=%.1fMiB physicalBaseline=%.1fMiB sampledPeak=%.1fMiB",
                size, first ?? -1,
                ProcessInfo.processInfo.systemUptime - begin, Double(usage.ru_maxrss) / 1_048_576, baseline,
                peak))
        XCTAssertNotNil(first)
        XCTAssertEqual(final, size)
    }
}
