import CoreData
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct LegacyArchive: Decodable {
    let format: Int
    let trips: [LegacyTripRow]
    let souvenirs: [LegacySouvenirRow]
}

struct LegacyMedia: Codable {
    let sha256: String?
    let issue: String?
    let referenceHash: String?
}

protocol LegacyRow: Codable {
    var id: UUID { get }
    var userId: UUID { get }
}

struct LegacyTripRow: LegacyRow {
    let id, userId: UUID
    let name, startDate, endDate, createdAt, updatedAt: String?
    let coverImage: LegacyMedia?
}

struct LegacySouvenirRow: LegacyRow {
    let id, userId: UUID
    let tripId: UUID?
    let name, notes, dateAcquired, address, city, country, createdAt, updatedAt: String?
    let categories: [String]?
    let latitude, longitude: Double?
    let images: [LegacyMedia]
}

struct LegacyImportIssue: Error, LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct LegacyImportCounts: Codable {
    var inserted = 0
    var skipped = 0
}

struct LegacyRowIssue: Codable {
    let entity: String
    let record: UUID
    let reason: String
}

struct LegacyImportResult: Codable {
    let owner: UUID
    let library: UUID
    var trips = LegacyImportCounts()
    var souvenirs = LegacyImportCounts()
    var issues: [LegacyRowIssue] = []
}

struct LegacyRendition {
    let display: Data
    let thumbnail: Data
    let width, height: Int
    let digest: String

    static func hash(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func read(_ media: LegacyMedia, in directory: URL) throws -> Self {
        guard let hash = media.sha256, hash.count == 64,
              hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw LegacyImportIssue(media.issue ?? "Missing original image digest")
        }
        let file = directory.appendingPathComponent(hash)
        guard file.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path ==
              directory.resolvingSymlinksInPath().standardizedFileURL.path,
              let original = try? Data(contentsOf: file), Self.hash(original) == hash else {
            throw LegacyImportIssue("Original missing or SHA-256 mismatch")
        }
        guard let source = CGImageSourceCreateWithData(original as CFData, nil) else {
            throw LegacyImportIssue("Original image cannot be decoded")
        }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2048]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw LegacyImportIssue("Original image cannot be decoded")
        }
        let side = min(image.width, image.height)
        let crop = CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)
        guard let square = image.cropping(to: crop),
              let context = CGContext(data: nil, width: 320, height: 320, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw LegacyImportIssue("Thumbnail cannot be drawn")
        }
        context.interpolationQuality = .high
        context.draw(square, in: CGRect(x: 0, y: 0, width: 320, height: 320))
        guard let thumb = context.makeImage() else { throw LegacyImportIssue("Thumbnail cannot be drawn") }
        return try Self(display: jpeg(image, quality: 0.82), thumbnail: jpeg(thumb, quality: 0.72),
                        width: image.width, height: image.height, digest: hash)
    }

    private static func jpeg(_ image: CGImage, quality: Double) throws -> Data {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw LegacyImportIssue("JPEG encoder unavailable")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality,
            kCGImageDestinationBackgroundColor: CGColor(gray: 1, alpha: 1)] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw LegacyImportIssue("JPEG encoding failed") }
        return output as Data
    }
}

/// Called on the writer context's queue. The offline driver serializes writers to its
/// destination. Each source row and all of its images commit together, including its identity.
struct LegacyImportRepository {
    let context: NSManagedObjectContext
    let store: NSPersistentStore
    let originals: URL

    func run(_ source: LegacyArchive, owner: UUID, into library: Library,
             didCommit: () -> Void = {}) throws -> LegacyImportResult {
        guard !context.hasChanges else { throw LegacyImportIssue("Use a clean writer context for the import") }
        guard source.format == 1, library.managedObjectContext === context,
              library.objectID.persistentStore === store, let libraryID = library.id else {
            throw LegacyImportIssue("Unknown archive format or destination library")
        }
        let trips = source.trips.filter { $0.userId == owner }
        let objects = source.souvenirs.filter { $0.userId == owner }
        guard !trips.isEmpty || !objects.isEmpty else { throw LegacyImportIssue("Owner has no records in this archive") }
        guard Set(trips.map(\.id)).count == trips.count, Set(objects.map(\.id)).count == objects.count else {
            throw LegacyImportIssue("Repeated source identifier within one owner's table")
        }
        var result = LegacyImportResult(owner: owner, library: libraryID)
        let tripIDs = Set(trips.map(\.id))
        func importRows<R: LegacyRow>(_ rows: [R], entity: String,
                                      write: (R, String) throws -> Void) throws -> LegacyImportCounts {
            var counts = LegacyImportCounts()
            for row in rows.sorted(by: { $0.id.uuidString < $1.id.uuidString }) {
                do {
                    let encoder = JSONEncoder()
                    encoder.outputFormatting = [.sortedKeys]
                    let fingerprint = try LegacyRendition.hash(encoder.encode(row))
                    if let existing = try lookup(entity, id: row.id, owner: owner, library: library) {
                        guard existing.value(forKey: "legacySourceHash") as? String == fingerprint else {
                            throw LegacyImportIssue("Changed source row; existing native record preserved")
                        }
                        counts.skipped += 1
                        continue
                    }
                    try write(row, fingerprint)
                    try context.save()
                    counts.inserted += 1
                    didCommit()
                } catch let problem as LegacyImportIssue {
                    context.rollback()
                    result.issues.append(LegacyRowIssue(entity: entity, record: row.id, reason: problem.message))
                } catch {
                    context.rollback()
                    throw error
                }
            }
            return counts
        }
        result.trips = try importRows(trips, entity: "Trip") { row, fingerprint in
            let item = try insert("Trip", as: Trip.self)
            item.id = UUID()
            item.library = library
            item.legacyOwnerID = owner
            item.legacyRecordID = row.id
            item.legacySourceHash = fingerprint
            item.title = row.name
            item.startDate = try day(row.startDate)
            item.startCalendarDay = row.startDate
            item.endDate = try day(row.endDate)
            item.endCalendarDay = row.endDate
            item.createdAt = try timestamp(row.createdAt)
            item.updatedAt = try timestamp(row.updatedAt)
            if let cover = row.coverImage {
                let image = try LegacyRendition.read(cover, in: originals)
                item.coverImageData = image.display
                item.coverThumbnailData = image.thumbnail
                item.legacyCoverSHA256 = image.digest
            }
        }
        let unresolvedTrips = Set(result.issues.map(\.record))
        result.souvenirs = try importRows(objects, entity: "Souvenir") { row, fingerprint in
            let item = try insert("Souvenir", as: Souvenir.self)
            if let id = row.tripId {
                guard tripIDs.contains(id), !unresolvedTrips.contains(id),
                      let trip = try lookup("Trip", id: id, owner: owner, library: library) as? Trip,
                      trip.deletedAt == nil else {
                    throw LegacyImportIssue("Trip missing, unresolved, or deleted in this owner and library")
                }
                item.trip = trip
            }
            item.id = UUID()
            item.library = library
            item.legacyOwnerID = owner
            item.legacyRecordID = row.id
            item.legacyTripID = row.tripId
            item.legacySourceHash = fingerprint
            item.title = row.name
            item.story = row.notes
            item.acquiredDate = try day(row.dateAcquired)
            item.acquiredCalendarDay = row.dateAcquired
            item.createdAt = try timestamp(row.createdAt)
            item.updatedAt = try timestamp(row.updatedAt)
            item.legacyAddress = row.address
            if let categories = row.categories {
                item.legacyCategoriesJSON = String(decoding: try JSONEncoder().encode(categories), as: UTF8.self)
            }
            item.gotItInName = row.address
            item.gotItInCity = row.city
            item.gotItInCountryCode = row.country
            switch (row.latitude, row.longitude) {
            case (nil, nil): break
            case let (lat?, lon?) where (-90...90).contains(lat) && (-180...180).contains(lon):
                item.legacyLatitude = NSNumber(value: lat)
                item.legacyLongitude = NSNumber(value: lon)
                item.gotItInLatitude = lat
                item.gotItInLongitude = lon
            default: throw LegacyImportIssue("Incomplete or invalid acquisition coordinates")
            }
            guard row.images.count <= Int(Int16.max) + 1 else { throw LegacyImportIssue("Photo order exceeds native capacity") }
            item.legacyPhotoCount = NSNumber(value: row.images.count)
            for (index, media) in row.images.enumerated() {
                let image: LegacyRendition
                do { image = try LegacyRendition.read(media, in: originals) }
                catch let error as LegacyImportIssue { throw LegacyImportIssue("Photo \(index + 1): \(error.message)") }
                let photo = try insert("PhotoAsset", as: PhotoAsset.self)
                photo.id = UUID()
                photo.souvenir = item
                photo.createdAt = item.createdAt
                photo.sortIndex = Int16(index)
                photo.isPrimary = index == 0
                photo.displayImageData = image.display
                photo.thumbnailData = image.thumbnail
                photo.pixelWidth = Int32(image.width)
                photo.pixelHeight = Int32(image.height)
                photo.legacyOriginalSHA256 = image.digest
            }
        }
        return result
    }

    private func lookup(_ entity: String, id: UUID, owner: UUID, library: Library) throws -> NSManagedObject? {
        let request = NSFetchRequest<NSManagedObject>(entityName: entity)
        request.affectedStores = [store]
        request.predicate = NSPredicate(format: "library == %@ AND legacyOwnerID == %@ AND legacyRecordID == %@",
                                        library, owner as NSUUID, id as NSUUID)
        request.fetchLimit = 2
        let matches = try context.fetch(request)
        guard matches.count < 2 else { throw LegacyImportIssue("Ambiguous destination identity") }
        return matches.first
    }

    private func insert<T: NSManagedObject>(_ name: String, as type: T.Type) throws -> T {
        guard let item = NSEntityDescription.insertNewObject(forEntityName: name, into: context) as? T else {
            throw LegacyImportIssue("Unexpected native entity class")
        }
        context.assign(item, to: store)
        return item
    }

    private func day(_ text: String?) throws -> Date? {
        guard let text else { return nil }
        guard let result = CivilDay.date(text, in: CivilDay.utc) else { throw LegacyImportIssue("Invalid calendar day") }
        return result
    }

    private func timestamp(_ text: String?) throws -> Date? {
        guard let text else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = parser.date(from: text) { return date }
        parser.formatOptions = [.withInternetDateTime]
        guard let date = parser.date(from: text) else { throw LegacyImportIssue("Invalid source timestamp") }
        return date
    }
}
