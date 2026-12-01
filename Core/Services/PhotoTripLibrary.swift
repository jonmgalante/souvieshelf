import CryptoKit
import Foundation
import Photos
import PhotosUI
import SQLite3
import UIKit

enum TripPhotoAccess: String, Codable, Sendable {
    case full, limited, denied, restricted, undecided
    var readable: Bool { self == .full || self == .limited }
    static var current: Self { from(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }
    static func from(_ status: PHAuthorizationStatus) -> Self {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .denied: .denied
        case .restricted: .restricted
        default: .undecided
        }
    }
}

struct PhotoInventory: Codable, Equatable, Sendable {
    let access: TripPhotoAccess
    let revision: Data
    let count: Int
}

struct TripImageBytes: Sendable {
    let display: Data
    let thumbnail: Data
}

enum DiscoveryError: LocalizedError {
    case accessChanged, unavailablePhoto, changedIndex, invalidDates, missingMatch, shelfChanged
    var errorDescription: String? {
        switch self {
        case .accessChanged: "Photos access changed. Review the photos available on this iPhone."
        case .unavailablePhoto:
            "This photo couldn’t be loaded. Try again when its iCloud copy is available, or deselect it."
        case .changedIndex: "The photo library changed. Refresh the suggestions and try again."
        case .invalidDates: "Choose a trip name and an end date on or after its start."
        case .missingMatch: "This trip is no longer on the shelf. Review the match before saving."
        case .shelfChanged: "This trip changed in Our Library. Review the updated selection before saving."
        }
    }
}

// Keep the lazy PhotoKit fetch result on this actor. Only a bounded range of PHAssets
// crosses each autorelease pool. No image request is made during this enumeration.
actor PhotoTripLibrary {
    private var assets: PHFetchResult<PHAsset>?
    func inventory() throws -> PhotoInventory {
        let access = TripPhotoAccess.current
        guard access.readable else {
            assets = nil
            throw DiscoveryError.accessChanged
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeCloudShared, .typeiTunesSynced]
        options.includeHiddenAssets = true
        let token = PHPhotoLibrary.shared().currentChangeToken
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var hash = SHA256()
        hash.update(data: try NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true))
        // Limited-selection membership may change without a change in access level or count.
        if access == .limited {
            for start in stride(from: 0, to: result.count, by: 256) {
                try Task.checkCancellation()
                autoreleasepool {
                    for i in start..<min(result.count, start + 256) {
                        hash.update(data: Data((result.object(at: i).localIdentifier + "\n").utf8))
                    }
                }
            }
        }
        assets = result
        return PhotoInventory(access: access, revision: Data(hash.finalize()), count: result.count)
    }

    func batch(from offset: Int, inventory: PhotoInventory, size: Int = 256) throws -> [DiscoveryAsset] {
        guard inventory.access == TripPhotoAccess.current, let assets, assets.count == inventory.count else {
            throw DiscoveryError.accessChanged
        }
        return autoreleasepool {
            (offset..<min(offset + size, assets.count)).map { index in
                let asset = assets.object(at: index)
                let point = asset.location?.coordinate
                return DiscoveryAsset(
                    id: asset.localIdentifier, date: asset.creationDate,
                    point: point.map { DiscoveryCoordinate(latitude: $0.latitude, longitude: $0.longitude) })
            }
        }
    }

    func hasAsset(_ id: String, at offset: Int) -> Bool {
        guard let assets, offset >= 0, offset < assets.count else { return false }
        return assets.object(at: offset).localIdentifier == id
    }

    func clear() { assets = nil }

    static func image(_ id: String, pixels: Int) async throws -> UIImage {
        guard TripPhotoAccess.current.readable,
            let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject
        else {
            throw DiscoveryError.unavailablePhoto
        }
        let request = DiscoveryImageRequest()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                request.start(continuation: continuation, asset: asset, pixels: pixels)
            }
        } onCancel: {
            request.cancel()
        }
    }

    static func contribution(_ id: String) async throws -> TripImageBytes {
        let image = try await image(id, pixels: 1600)
        try Task.checkCancellation()
        // Render new JPEGs. Original EXIF, GPS, filename and Photos identifiers stay private.
        func render(_ maxSide: CGFloat, quality: CGFloat) throws -> Data {
            let scale = min(1, maxSide / max(image.size.width, image.size.height, 1))
            let size = CGSize(
                width: max(1, round(image.size.width * scale)), height: max(1, round(image.size.height * scale))
            )
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(
                withCompressionQuality: quality
            ) { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            guard !data.isEmpty else { throw DiscoveryError.unavailablePhoto }
            return data
        }
        return try TripImageBytes(display: render(1600, quality: 0.83), thumbnail: render(320, quality: 0.8))
    }
}

private final class DiscoveryImageRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<UIImage, Error>?
    private var requestID: PHImageRequestID?
    private var cancelled = false

    func start(continuation: CheckedContinuation<UIImage, Error>, asset: PHAsset, pixels: Int) {
        lock.lock()
        if cancelled {
            lock.unlock()
            continuation.resume(throwing: CancellationError())
            return
        }
        self.continuation = continuation
        lock.unlock()
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let size = CGSize(width: pixels, height: pixels)
        let id = PHImageManager.default().requestImage(
            for: asset, targetSize: size, contentMode: .aspectFit, options: options
        ) { [weak self] image, info in
            guard (info?[PHImageResultIsDegradedKey] as? Bool) != true else { return }
            self?.finish(image.map { .success($0) } ?? .failure(DiscoveryError.unavailablePhoto))
        }
        lock.lock()
        requestID = id
        let stop = cancelled
        lock.unlock()
        if stop { PHImageManager.default().cancelImageRequest(id) }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let id = requestID
        lock.unlock()
        if let id { PHImageManager.default().cancelImageRequest(id) }
        finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<UIImage, Error>) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(with: result)
    }
}

// An indexed, bundled GeoNames gazetteer. Coordinates never leave the phone for place lookup.
final class OfflineTripPlaces {
    private var database: OpaquePointer?
    private var query: OpaquePointer?
    private var cache: [Int64: TripPlace] = [:]

    init(url: URL? = Bundle.main.url(forResource: "TripPlaces", withExtension: "sqlite")) {
        guard let url, sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            return
        }
        sqlite3_prepare_v2(
            database, "SELECT lat, lon, name, country, zone FROM place WHERE cell=?1", -1, &query, nil)
    }
    deinit {
        sqlite3_finalize(query)
        sqlite3_close(database)
    }

    func place(at p: DiscoveryCoordinate) -> TripPlace {
        let key =
            Int64((p.latitude * 100).rounded() + 9000) * 40000 + Int64((p.longitude * 100).rounded() + 18000)
        if let value = cache[key] { return value }
        var best: (Double, TripPlace)?
        let lat = Int(floor(p.latitude))
        let lon = Int(floor(p.longitude))
        if let query {
            for y in max(-90, lat - 1)...min(89, lat + 1) {
                for x in (lon - 1)...(lon + 1) {
                    sqlite3_reset(query)
                    sqlite3_bind_int(query, 1, Int32((y + 90) * 360 + ((x + 180) % 360 + 360) % 360))
                    while sqlite3_step(query) == SQLITE_ROW {
                        let point = DiscoveryCoordinate(
                            latitude: Double(sqlite3_column_int(query, 0)) / 100_000,
                            longitude: Double(sqlite3_column_int(query, 1)) / 100_000)
                        let km = p.distance(to: point)
                        guard km <= 55, km < (best?.0 ?? .infinity) else { continue }
                        let code = String(cString: sqlite3_column_text(query, 3))
                        let name = String(cString: sqlite3_column_text(query, 2))
                        best = (
                            km,
                            TripPlace(
                                name: name,
                                country: Locale.current.localizedString(forRegionCode: code) ?? code,
                                point: point, timeZone: String(cString: sqlite3_column_text(query, 4)))
                        )
                    }
                }
            }
        }
        let fallback = DiscoveryCoordinate(
            latitude: (p.latitude * 10).rounded() / 10, longitude: (p.longitude * 10).rounded() / 10)
        let place =
            best?.1
            ?? TripPlace(
                name: String(format: "%.1f°, %.1f°", fallback.latitude, fallback.longitude),
                country: "", point: fallback, timeZone: nil)
        if cache.count >= 8192 { cache.removeAll(keepingCapacity: true) }
        cache[key] = place
        return place
    }
}

final class TripPhotoChanges: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    let changed: @Sendable () -> Void
    init(_ changed: @escaping @Sendable () -> Void) { self.changed = changed }
    func photoLibraryDidChange(_ changeInstance: PHChange) { changed() }
}
