import CoreData
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Binding: Codable, Equatable {
    let owner, library: UUID
}

func emit(_ data: Data) {
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data([10]))
}

func json(_ value: Any?) -> Any { value ?? NSNull() }

func dimensions(_ data: Data) throws -> [Int] {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          CGImageSourceGetType(source) as String? == UTType.jpeg.identifier,
          let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
        throw LegacyImportIssue("Unreadable saved JPEG")
    }
    return [image.width, image.height]
}

func mediaAudit(_ sha: String?, _ display: Data?, _ thumb: Data?, originals: URL) throws -> Any {
    if sha == nil && display == nil && thumb == nil { return NSNull() }
    guard let sha, let display, let thumb else { throw LegacyImportIssue("Incomplete saved image") }
    let expected = try LegacyRendition.read(LegacyMedia(sha256: sha, issue: nil, referenceHash: nil), in: originals)
    let displayHash = LegacyRendition.hash(display)
    let thumbHash = LegacyRendition.hash(thumb)
    guard displayHash == LegacyRendition.hash(expected.display), thumbHash == LegacyRendition.hash(expected.thumbnail)
    else { throw LegacyImportIssue("Saved image differs from rendering its archived original") }
    return try ["original": sha, "displaySHA256": displayHash, "thumbnailSHA256": thumbHash,
                "displayPixels": dimensions(display), "thumbnailPixels": dimensions(thumb)] as [String: Any]
}

func snapshot(_ context: NSManagedObjectContext, library: Library, originals: URL) throws -> Data {
    let tripRequest = Trip.fetchRequest()
    let itemRequest = Souvenir.fetchRequest()
    let predicate = NSPredicate(format: "library == %@", library)
    tripRequest.predicate = predicate
    itemRequest.predicate = predicate
    let sort = [NSSortDescriptor(key: "id", ascending: true)]
    tripRequest.sortDescriptors = sort
    itemRequest.sortDescriptors = sort
    let trips: [[String: Any]] = try context.fetch(tripRequest).map { trip in
        try ["native": json(trip.id?.uuidString), "owner": json(trip.legacyOwnerID?.uuidString),
             "source": json(trip.legacyRecordID?.uuidString), "name": json(trip.title),
             "createdAt": json(trip.createdAt?.timeIntervalSince1970), "updatedAt": json(trip.updatedAt?.timeIntervalSince1970),
             "start": json(trip.startCalendarDay), "end": json(trip.endCalendarDay),
             "startUTC": json(trip.startDate.map { CivilDay.string($0, in: CivilDay.utc) }),
             "endUTC": json(trip.endDate.map { CivilDay.string($0, in: CivilDay.utc) }),
             "cover": mediaAudit(trip.legacyCoverSHA256, trip.coverImageData, trip.coverThumbnailData, originals: originals)]
    }
    let objects: [[String: Any]] = try context.fetch(itemRequest).map { item in
        let photos = (item.photos as? Set<PhotoAsset> ?? []).sorted { $0.sortIndex < $1.sortIndex }
        let evidence: [[String: Any]] = try photos.map { photo in
            try ["native": json(photo.id?.uuidString), "index": Int(photo.sortIndex), "primary": photo.isPrimary,
                 "pixels": [Int(photo.pixelWidth), Int(photo.pixelHeight)],
                 "image": mediaAudit(photo.legacyOriginalSHA256, photo.displayImageData, photo.thumbnailData, originals: originals)]
        }
        return ["native": json(item.id?.uuidString), "owner": json(item.legacyOwnerID?.uuidString),
                "source": json(item.legacyRecordID?.uuidString), "name": json(item.title), "notes": json(item.story),
                "createdAt": json(item.createdAt?.timeIntervalSince1970), "updatedAt": json(item.updatedAt?.timeIntervalSince1970),
                "day": json(item.acquiredCalendarDay),
                "dayUTC": json(item.acquiredDate.map { CivilDay.string($0, in: CivilDay.utc) }),
                "trip": json(item.trip?.legacyRecordID?.uuidString), "tripOwner": json(item.trip?.legacyOwnerID?.uuidString),
                "nativeTrip": json(item.trip?.id?.uuidString), "sourceTrip": json(item.legacyTripID?.uuidString),
                "address": json(item.legacyAddress), "placeName": json(item.gotItInName), "city": json(item.gotItInCity),
                "country": json(item.gotItInCountryCode), "latitude": item.gotItInLatitude, "longitude": item.gotItInLongitude,
                "sourceLatitude": json(item.legacyLatitude), "sourceLongitude": json(item.legacyLongitude),
                "categories": json(item.legacyCategoriesJSON), "sourcePhotoCount": json(item.legacyPhotoCount), "photos": evidence]
    }
    let totalPhotos = try context.count(for: PhotoAsset.fetchRequest())
    return try JSONSerialization.data(withJSONObject: ["library": json(library.id?.uuidString),
        "trips": trips, "souvenirs": objects, "storePhotos": totalPhotos], options: [.sortedKeys])
}

func readArchive(_ url: URL, owner: UUID) throws -> LegacyArchive {
    guard let raw = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any],
          raw["format"] as? Int == 1 else { throw LegacyImportIssue("Unrecognized archive") }
    var scoped: [String: Any] = ["format": 1]
    for table in ["trips", "souvenirs"] {
        guard let rows = raw[table] as? [[String: Any]] else { throw LegacyImportIssue("Missing source table") }
        scoped[table] = rows.filter { row in
            guard let key = row["user_id"] as? String else { return false }
            return UUID(uuidString: key) == owner
        }
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(LegacyArchive.self, from: JSONSerialization.data(withJSONObject: scoped))
}

func run() throws {
    let args = Array(CommandLine.arguments.dropFirst())
    guard args.count >= 5, let ownerID = UUID(uuidString: args[3]), let libraryID = UUID(uuidString: args[4]) else {
        throw LegacyImportIssue("Usage: legacy-shelf init|import|snapshot|edit-story PACKAGE DESTINATION OWNER-UUID LIBRARY-UUID [pause-after N | record-UUID story-file]")
    }
    let action = args[0]
    guard ["init", "import", "snapshot", "edit-story"].contains(action) else { throw LegacyImportIssue("Unknown action") }
    let fm = FileManager.default
    let package = URL(fileURLWithPath: args[1], isDirectory: true)
    let originals = package.appendingPathComponent("originals", isDirectory: true)
    let destination = URL(fileURLWithPath: args[2], isDirectory: true)
    if action == "init" { try fm.createDirectory(at: destination, withIntermediateDirectories: true) }
    let lock = open(destination.appendingPathComponent(".rehearsal.lock").path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
    guard lock >= 0 else { throw LegacyImportIssue("Could not open the rehearsal destination") }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw LegacyImportIssue("Another rehearsal writer is using this destination") }
    let receipt = destination.appendingPathComponent("rehearsal-binding.json")
    let binding = Binding(owner: ownerID, library: libraryID)
    if fm.fileExists(atPath: receipt.path) {
        guard try JSONDecoder().decode(Binding.self, from: Data(contentsOf: receipt)) == binding else {
            throw LegacyImportIssue("Source owner or destination library differs from this rehearsal's binding")
        }
    } else {
        guard action == "init", try fm.contentsOfDirectory(atPath: destination.path) == [".rehearsal.lock"] else {
            throw LegacyImportIssue("Initialize a fresh rehearsal folder first")
        }
        try JSONEncoder().encode(binding).write(to: receipt, options: .atomic)
    }
    let modelURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.deletingLastPathComponent()
        .appendingPathComponent("SouvieShelfModel.momd")
    guard let model = NSManagedObjectModel(contentsOf: modelURL) else { throw LegacyImportIssue("Compiled model missing") }
    let db = destination.appendingPathComponent("SouvieShelf-Private.sqlite")
    guard action == "init" || fm.fileExists(atPath: db.path) else { throw LegacyImportIssue("Bound store is missing") }
    let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
    let store = try coordinator.addPersistentStore(type: .sqlite, configuration: "Private", at: db,
        options: [NSPersistentHistoryTrackingKey: true, NSPersistentStoreRemoteChangeNotificationPostOptionKey: true,
                  NSMigratePersistentStoresAutomaticallyOption: true, NSInferMappingModelAutomaticallyOption: true])
    let context = NSManagedObjectContext(.mainQueue)
    context.persistentStoreCoordinator = coordinator
    context.undoManager = nil
    let shelves = try context.fetch(Library.fetchRequest())
    if shelves.isEmpty && action == "init" {
        let library = NSEntityDescription.insertNewObject(forEntityName: "Library", into: context) as! Library
        library.id = libraryID
        library.title = "Our Library"
        library.createdAt = .now
        library.updatedAt = library.createdAt
        context.assign(library, to: store)
        try context.save()
    }
    let registered = try context.fetch(Library.fetchRequest())
    guard registered.count == 1, let library = registered.first, library.id == libraryID else {
        throw LegacyImportIssue("The native library does not match the rehearsal binding")
    }
    switch action {
    case "init":
        emit(try JSONEncoder().encode(binding))
    case "import":
        let archive = try readArchive(package.appendingPathComponent("content.json"), owner: ownerID)
        let pause = args.count == 7 && args[5] == "pause-after" ? Int(args[6]) : nil
        guard args.count == 5 || (pause ?? 0) > 0 else { throw LegacyImportIssue("Invalid pause-after checkpoint") }
        var commits = 0
        let writer = LegacyImportRepository(context: context, store: store, originals: originals)
        let result = try writer.run(archive, owner: ownerID, into: library) {
            commits += 1
            if commits == pause {
                emit(Data("{\"checkpoint\":\(commits)}".utf8))
                raise(SIGSTOP)
            }
        }
        emit(try JSONEncoder().encode(result))
    case "snapshot":
        emit(try snapshot(context, library: library, originals: originals))
    case "edit-story":
        guard args.count == 7, let source = UUID(uuidString: args[5]) else { throw LegacyImportIssue("Choose one imported souvenir") }
        let request = Souvenir.fetchRequest()
        request.predicate = NSPredicate(format: "library == %@ AND legacyOwnerID == %@ AND legacyRecordID == %@",
                                        library, ownerID as NSUUID, source as NSUUID)
        let matches = try context.fetch(request)
        guard matches.count == 1, let item = matches.first else { throw LegacyImportIssue("One native souvenir required") }
        item.story = try String(contentsOfFile: args[6], encoding: .utf8)
        item.updatedAt = .now
        try context.save()
    default: break
    }
    context.reset()
    try coordinator.remove(store)
}

umask(0o077)
do { try run() } catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
