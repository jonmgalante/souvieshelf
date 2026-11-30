import CoreData
import UIKit
import XCTest
@testable import SouvieShelf

@MainActor
final class LegacyImportTests: XCTestCase {
    private let owner = UUID()
    private let record = UUID()

    private func row(owner: UUID, id: UUID, title: String = "  Paper   ticket  ", trip: UUID? = nil,
                     images: [LegacyMedia] = []) -> LegacySouvenirRow {
        LegacySouvenirRow(id: id, userId: owner, tripId: trip, name: title, notes: nil, dateAcquired: "2020-02-29",
                          address: "  Quay  7\nGate B ", city: "Port", country: "Country", createdAt: nil, updatedAt: nil,
                          categories: ["Blue", "Blue", " 青 "], latitude: 0, longitude: 12, images: images)
    }

    private func shelf() async throws -> (PersistenceController, PersistenceBackedAppBackend, ActiveLibraryContext, Library, LegacyImportRepository) {
        let persistence = try PersistenceController.inMemory()
        let backend = PersistenceBackedAppBackend(persistenceController: persistence,
                                                 iCloudStatusProvider: FixedICloudStatusProvider(fixedStatus: .unavailable))
        let selected = try await backend.createLibrary(title: "Our Library")
        let context = persistence.viewContext
        let library = try XCTUnwrap(context.fetch(Library.fetchRequest()).first)
        let store = try persistence.persistentStore(for: selected.storeScope)
        let writer = LegacyImportRepository(context: context, store: store,
                                           originals: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        return (persistence, backend, selected, library, writer)
    }

    func testNativeEditOfPhotoLessImportAndSoftDeleteSurviveRetries() async throws {
        let (persistence, backend, selected, library, writer) = try await shelf()
        let source = LegacyArchive(format: 1, trips: [], souvenirs: [row(owner: owner, id: record)])
        XCTAssertEqual(try writer.run(source, owner: owner, into: library).souvenirs.inserted, 1)
        let context = persistence.viewContext
        let item = try XCTUnwrap(context.fetch(Souvenir.fetchRequest()).first)
        let id = try XCTUnwrap(item.id)
        XCTAssertTrue(item.isPhotoLessImport)
        item.legacyPhotoCount = 2
        XCTAssertFalse(item.isPhotoLessImport)
        XCTAssertNil(SouvenirEditSnapshot(souvenir: item))
        context.rollback()
        let snapshot = try XCTUnwrap(SouvenirEditSnapshot(souvenir: item))
        let editor = EditSouvenirViewModel(snapshot: snapshot, activeLibraryContext: selected, souvenirRepository: backend,
                                           photoImporter: LivePhotoImportService())
        XCTAssertTrue(editor.canSave)
        editor.story = "A native edit."
        let saved = await editor.save()
        XCTAssertTrue(saved, editor.errorMessage ?? "")
        context.refresh(item, mergeChanges: false)
        let retried = try writer.run(source, owner: owner, into: library)
        XCTAssertTrue(retried.issues.isEmpty)
        XCTAssertEqual(retried.souvenirs.skipped, 1)
        XCTAssertEqual(item.story, "A native edit.")
        XCTAssertEqual(item.title, "  Paper   ticket  ")
        XCTAssertEqual(item.gotItInName, item.legacyAddress)
        XCTAssertEqual(item.gotItInName, "  Quay  7\nGate B ")
        XCTAssertEqual(item.acquiredCalendarDay, "2020-02-29")
        XCTAssertEqual(item.photos?.count, 0)
        let json = try XCTUnwrap(item.legacyCategoriesJSON?.data(using: .utf8))
        XCTAssertEqual(try JSONDecoder().decode([String].self, from: json), ["Blue", "Blue", " 青 "])
        XCTAssertNil(item.fromName)
        try await backend.softDeleteSouvenir(id: id, libraryContext: selected)
        context.refresh(item, mergeChanges: false)
        XCTAssertNotNil(item.deletedAt)
        XCTAssertEqual(try writer.run(source, owner: owner, into: library).souvenirs.skipped, 1)
        XCTAssertNotNil(item.deletedAt)
        XCTAssertEqual(try context.count(for: Souvenir.fetchRequest()), 1)
    }

    func testOwnerQualifiedIdentityAndFailuresStayInScope() async throws {
        let (persistence, _, _, library, writer) = try await shelf()
        let other = UUID()
        let tripID = UUID()
        let trip = LegacyTripRow(id: tripID, userId: owner, name: "Same trip", startDate: nil,
                                 endDate: nil, createdAt: nil, updatedAt: nil, coverImage: nil)
        let foreignTrip = row(owner: other, id: UUID(), trip: tripID)
        try FileManager.default.createDirectory(at: writer.originals, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: writer.originals) }
        let bytes = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).pngData {
            $0.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
        }
        let digest = LegacyRendition.hash(bytes)
        try bytes.write(to: writer.originals.appendingPathComponent(digest))
        let wrongHash = String(repeating: "0", count: 64)
        try bytes.write(to: writer.originals.appendingPathComponent(wrongHash))
        let missingImage = row(owner: other, id: UUID(), images: [
            LegacyMedia(sha256: digest, issue: nil, referenceHash: nil),
            LegacyMedia(sha256: wrongHash, issue: nil, referenceHash: nil)])
        let source = LegacyArchive(format: 1, trips: [trip], souvenirs: [
            row(owner: owner, id: record, trip: tripID), row(owner: other, id: record), foreignTrip, missingImage])
        XCTAssertTrue(try writer.run(source, owner: owner, into: library).issues.isEmpty)
        let receipt = try writer.run(source, owner: other, into: library)
        XCTAssertEqual(receipt.souvenirs.inserted, 1)
        XCTAssertEqual(Set(receipt.issues.map(\.record)), [foreignTrip.id, missingImage.id])
        XCTAssertTrue(receipt.issues.first { $0.record == missingImage.id }?.reason.contains("Photo 2") == true)
        let context = persistence.viewContext
        let items = try context.fetch(Souvenir.fetchRequest())
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(Set(items.compactMap(\.id)).count, 2)
        XCTAssertEqual(Set(items.compactMap(\.legacyRecordID)), [record])
        XCTAssertEqual(Set(items.compactMap(\.legacyOwnerID)), [owner, other])
        XCTAssertEqual(items.first { $0.legacyOwnerID == owner }?.trip?.legacyOwnerID, owner)
        XCTAssertNil(items.first { $0.legacyOwnerID == other }?.trip)
        XCTAssertEqual(try context.count(for: PhotoAsset.fetchRequest()), 0)
        let changed = LegacyArchive(format: 1, trips: [], souvenirs: [row(owner: other, id: record, title: "Source changed")])
        let conflict = try writer.run(changed, owner: other, into: library)
        XCTAssertEqual(conflict.issues.map(\.record), [record])
        XCTAssertEqual(conflict.souvenirs.inserted, 0)
        XCTAssertEqual(items.first { $0.legacyOwnerID == other }?.title, "  Paper   ticket  ")
    }

    func testCalendarDayAndMapAxes() throws {
        let west = try XCTUnwrap(TimeZone(secondsFromGMT: -12 * 3600))
        let east = try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati"))
        for zone in [west, east, TimeZone(identifier: "America/New_York")!] {
            for value in ["2020-02-29", "2023-11-05", "2024-03-10"] {
                let date = try XCTUnwrap(CivilDay.date(value, in: zone))
                XCTAssertEqual(CivilDay.string(date, in: zone), value)
            }
            XCTAssertNil(CivilDay.date("2021-02-29", in: zone))
            XCTAssertNil(CivilDay.date(nil, in: zone))
        }
        XCTAssertNotNil(MapPresentationLogic.coordinate(latitude: 0, longitude: 12.5))
        XCTAssertNotNil(MapPresentationLogic.coordinate(latitude: 45.5, longitude: 0))
        XCTAssertNil(MapPresentationLogic.coordinate(latitude: 0, longitude: 0))
    }

    func testCopiesOfPreviousPhotoModelReopenAndSaveInBothConfigurations() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = try XCTUnwrap(Bundle.main.url(forResource: "SouvieShelfModel", withExtension: "momd"))
        let previous = try XCTUnwrap(NSManagedObjectModel(contentsOf: bundle.appendingPathComponent("OnePhoto.mom")))
        let current = try XCTUnwrap(NSManagedObjectModel(contentsOf: bundle))
        for scope in StoreScope.allCases {
            let name = scope.configurationName
            let original = folder.appendingPathComponent(name + "-previous.sqlite")
            let copy = folder.appendingPathComponent(name + "-copy.sqlite")
            let old = NSPersistentStoreCoordinator(managedObjectModel: previous)
            let store = try old.addPersistentStore(type: .sqlite, configuration: name, at: original)
            let before = NSManagedObjectContext(.mainQueue)
            before.persistentStoreCoordinator = old
            let library = NSEntityDescription.insertNewObject(forEntityName: "Library", into: before)
            let trip = NSEntityDescription.insertNewObject(forEntityName: "Trip", into: before)
            let item = NSEntityDescription.insertNewObject(forEntityName: "Souvenir", into: before)
            let photo = NSEntityDescription.insertNewObject(forEntityName: "PhotoAsset", into: before)
            let photoID = UUID()
            let captured = Date(timeIntervalSince1970: 1_700_000_000)
            library.setValue(UUID(), forKey: "id")
            trip.setValue(library, forKey: "library")
            trip.setValue("Old trip", forKey: "title")
            item.setValue(library, forKey: "library")
            item.setValue(trip, forKey: "trip")
            item.setValue("Old story", forKey: "story")
            photo.setValue(item, forKey: "souvenir")
            photo.setValue(photoID, forKey: "id")
            photo.setValue(captured, forKey: "capturedAt")
            photo.setValue(true, forKey: "isPrimary")
            photo.setValue(Data([2, 3, 4]), forKey: "displayImageData")
            try before.save()
            before.reset()
            try old.remove(store)
            // Core Data's store-copy API includes WAL and external files when present.
            try old.replacePersistentStore(at: copy, withPersistentStoreFrom: original, type: .sqlite)
            let next = NSPersistentStoreCoordinator(managedObjectModel: current)
            let options = [NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true]
            let migrated = try next.addPersistentStore(type: .sqlite, configuration: name, at: copy, options: options)
            let after = NSManagedObjectContext(.mainQueue)
            after.persistentStoreCoordinator = next
            let asset = try XCTUnwrap(after.fetch(PhotoAsset.fetchRequest()).first)
            XCTAssertEqual(asset.id, photoID)
            XCTAssertEqual(asset.capturedAt, captured)
            XCTAssertTrue(asset.isPrimary)
            XCTAssertEqual(asset.displayImageData, Data([2, 3, 4]))
            XCTAssertEqual(asset.souvenir?.trip?.title, "Old trip")
            XCTAssertEqual(asset.souvenir?.story, "Old story")
            XCTAssertNil(asset.souvenir?.legacyOwnerID)
            XCTAssertNil(asset.souvenir?.acquiredCalendarDay)
            XCTAssertNil(asset.souvenir?.trip?.coverImageData)
            XCTAssertNil(asset.legacyOriginalSHA256)
            asset.souvenir?.story = "Saved after migration"
            try after.save()
            after.reset()
            try next.remove(migrated)
            _ = try next.addPersistentStore(type: .sqlite, configuration: name, at: copy)
            XCTAssertEqual(try after.fetch(Souvenir.fetchRequest()).first?.story, "Saved after migration")
        }
    }
}
