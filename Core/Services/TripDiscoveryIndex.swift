import CryptoKit
import Foundation

private struct TripOrigin: Codable {
    var key: String
    var start: Int
    var end: Int
    var places: [DiscoveryCoordinate]
    init(_ item: TripSuggestion) {
        key = item.id
        start = item.start
        end = item.end
        places = item.stops.map(\.point)
    }
    func matches(_ item: TripSuggestion) -> Bool {
        if item.id == key { return true }
        guard start <= item.end, end >= item.start else { return false }
        return places.contains { saved in item.stops.contains { saved.distance(to: $0.point) < 80 } }
    }
}

private struct DiscoveryDecisions: Codable {
    var suppressed: [String: TripOrigin] = [:]
    var edited: [String: TripSuggestion] = [:]
    var tripIDs: [String: UUID] = [:]
    var photoIDs: [String: UUID] = [:]
    // Optional so journals from before draft selections and extensions still decode.
    var accepted: [String: AcceptedDiscovery]?
    var draftSelections: [String: Set<String>]?
}

private struct AcceptedDiscovery: Codable {
    let tripID: UUID
    var observed: TripOrigin
}

struct DiscoveryProgress: Sendable {
    var consumed: Int
    var total: Int
    var suggestions: [TripSuggestion]
    var draftSelections: [String: Set<String>]
}

private struct DiscoveryPage: Codable {
    var offset: Int
    var count: Int
    var first: Date?
    var last: Date?
}

private struct DiscoveryCheckpoint: Codable {
    var inventory: PhotoInventory
    var offset: Int = 0
    var pages: [DiscoveryPage] = []
}

// The index and decision journal live outside both NSPersistentCloudKitContainer stores.
// Each page is atomically published before the checkpoint advances. Its filename is
// deterministic, so a crash between those writes safely replays the page.
actor TripDiscoveryIndex {
    let root: URL
    private let places: OfflineTripPlaces
    private var checkpoint: DiscoveryCheckpoint?
    private var evidence = TripEvidence()
    private var journal: DiscoveryDecisions?
    private var raw: [TripSuggestion] = []
    private let files = FileManager.default
    private var indexRoot: URL { root.appendingPathComponent("Metadata", isDirectory: true) }
    private var manifest: URL { indexRoot.appendingPathComponent("checkpoint.json") }
    private var journalURL: URL { root.appendingPathComponent("decisions.json") }

    static func directory(libraryID: UUID) -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PrivateTripDiscovery", isDirectory: true)
            .appendingPathComponent(libraryID.uuidString, isDirectory: true)
    }

    init(root: URL, gazetteer: URL? = Bundle.main.url(forResource: "TripPlaces", withExtension: "sqlite")) {
        self.root = root
        places = OfflineTripPlaces(url: gazetteer)
    }

    private func directories() throws {
        try files.createDirectory(
            at: root, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var directory = root
        var properties = URLResourceValues()
        properties.isExcludedFromBackup = true
        try directory.setResourceValues(properties)
        try files.createDirectory(at: indexRoot, withIntermediateDirectories: true)
        if journal == nil {
            journal =
                files.fileExists(atPath: journalURL.path)
                ? try JSONDecoder().decode(DiscoveryDecisions.self, from: Data(contentsOf: journalURL))
                : DiscoveryDecisions()
        }
    }

    private func saveJournal(_ value: DiscoveryDecisions) throws {
        try JSONEncoder().encode(value).write(
            to: journalURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        journal = value
    }

    // Older journals recorded a dismissal for both Dismiss and Save. A reserved
    // UUID that actually exists on this shelf identifies a completed new-trip save.
    func recoverAcceptedTrips(on shelf: Set<UUID>) throws -> DiscoveryProgress? {
        try directories()
        guard var book = journal else { return nil }
        var accepted = book.accepted ?? [:]
        for (key, origin) in book.suppressed where accepted[key] == nil && book.edited[key] == nil {
            if let id = book.tripIDs[key], shelf.contains(id) {
                accepted[key] = AcceptedDiscovery(tripID: id, observed: origin)
            }
        }
        guard accepted.count > (book.accepted?.count ?? 0) else { return nil }
        book.accepted = accepted
        try saveJournal(book)
        return try progress()
    }

    private func photoKey(_ id: String) -> String {
        Data(SHA256.hash(data: Data(id.utf8))).base64EncodedString()
    }

    private func file(_ offset: Int) -> URL { indexRoot.appendingPathComponent("page-\(offset).json") }
    private func read(_ page: DiscoveryPage) throws -> [DiscoveryAsset] {
        try JSONDecoder().decode([DiscoveryAsset].self, from: Data(contentsOf: file(page.offset)))
    }

    private func accumulate(_ items: [DiscoveryAsset]) {
        for item in items { evidence.add(item, place: item.point.map { places.place(at: $0) }) }
    }

    func purgeMetadata() throws {
        checkpoint = nil
        raw = []
        evidence = TripEvidence()
        if files.fileExists(atPath: indexRoot.path) { try files.removeItem(at: indexRoot) }
    }

    func prepare(_ inventory: PhotoInventory) throws -> DiscoveryProgress {
        try Task.checkCancellation()
        try directories()
        if checkpoint?.inventory == inventory { return try progress() }
        if files.fileExists(atPath: manifest.path),
            let saved = try? JSONDecoder().decode(DiscoveryCheckpoint.self, from: Data(contentsOf: manifest)),
            saved.inventory == inventory
        {
            evidence = TripEvidence()
            do {
                for page in saved.pages {
                    try Task.checkCancellation()
                    accumulate(try read(page))
                }
                checkpoint = saved
                return try progress()
            } catch is CancellationError { throw CancellationError() } catch
            { /* A damaged metadata page can be rebuilt from authorized PhotoKit metadata. */  }
        }
        try purgeMetadata()
        try directories()
        checkpoint = DiscoveryCheckpoint(inventory: inventory)
        return try progress()
    }

    func lastCommittedAsset() throws -> (offset: Int, id: String)? {
        guard let page = checkpoint?.pages.last, let last = try read(page).last else { return nil }
        return (page.offset + page.count - 1, last.id)
    }

    func append(_ items: [DiscoveryAsset], at offset: Int, inventory: PhotoInventory) throws
        -> DiscoveryProgress
    {
        try Task.checkCancellation()
        guard var state = checkpoint, state.inventory == inventory, state.offset == offset,
            !items.isEmpty, offset + items.count <= inventory.count
        else { throw DiscoveryError.changedIndex }
        let dates = items.compactMap(\.date)
        try JSONEncoder().encode(items).write(
            to: file(offset), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        state.pages.append(
            DiscoveryPage(offset: offset, count: items.count, first: dates.min(), last: dates.max()))
        state.offset += items.count
        try JSONEncoder().encode(state).write(
            to: manifest, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        checkpoint = state
        accumulate(items)
        return try progress()
    }

    func assets(for item: TripSuggestion) throws -> [DiscoveryAsset] {
        let lo = TripDay.date(item.start - 1)
        let hi = TripDay.date(item.end + 2)
        var result: [DiscoveryAsset] = []
        for page in checkpoint?.pages ?? [] {
            try Task.checkCancellation()
            guard let first = page.first, let last = page.last, last >= lo, first <= hi else { continue }
            result.append(contentsOf: try read(page).filter(item.contains))
        }
        return result.sorted { ($0.date ?? .distantPast, $0.id) < ($1.date ?? .distantPast, $1.id) }
    }

    func progress() throws -> DiscoveryProgress {
        try directories()
        raw = evidence.suggestions()
        let book = journal ?? DiscoveryDecisions()
        let hidden = Array(book.suppressed.values)
        let accepted = book.accepted ?? [:]
        var visible = raw.compactMap { item -> TripSuggestion? in
            var saved = accepted[item.id]
            if saved == nil {
                let related = accepted.values.filter { $0.observed.matches(item) }
                if related.count == 1, let match = related.first,
                   raw.filter(match.observed.matches).count == 1 { saved = match }
            }
            if let saved {
                let previous = saved.observed
                guard book.edited[previous.key] == nil,
                    item.start < previous.start || item.end > previous.end else { return nil }
                var proposal = item
                proposal.id = previous.key
                proposal.sources = [previous.key]
                proposal.extensionTripID = saved.tripID
                return proposal
            }
            return hidden.contains { $0.matches(item) } ? nil : item
        }
        var selections: [String: Set<String>] = [:]
        for var edit in book.edited.values {
            let manual = edit.sources.isEmpty
            let hasEvidence = raw.contains { item in
                edit.sources.contains(item.id)
                    || edit.sources.contains { book.suppressed[$0]?.matches(item) == true }
            }
            let kept = book.draftSelections?[edit.id] ?? []
            guard manual || hasEvidence || !kept.isEmpty else { continue }
            let refs = try assets(for: edit)
            if !kept.isEmpty {
                selections[edit.id] = Set(refs.map(\.id).filter { kept.contains(photoKey($0)) })
            }
            guard manual || hasEvidence || selections[edit.id]?.isEmpty == false else {
                selections.removeValue(forKey: edit.id)
                continue
            }
            edit.count = refs.count
            edit.withoutLocation = refs.filter { $0.point == nil }.count
            if !refs.isEmpty {
                edit.previews = [refs[0].id, refs[refs.count / 2].id, refs[refs.count - 1].id].reduce(into: [])
                {
                    if !$0.contains($1) { $0.append($1) }
                }
            }
            visible.append(edit)
        }
        return DiscoveryProgress(
            consumed: checkpoint?.offset ?? 0, total: checkpoint?.inventory.count ?? 0,
            suggestions: visible.sorted { ($0.start, $0.id) > ($1.start, $1.id) },
            draftSelections: selections)
    }

    // Only a completed shelf save binds a suggestion to a shared trip. Capture the
    // evidence the user reviewed, even if a newer scan page arrived during review.
    func replace(_ old: [TripSuggestion], with new: [TripSuggestion],
                 keeping selections: [String: Set<String>] = [:], acceptedTripID: UUID? = nil) throws -> DiscoveryProgress {
        try directories()
        var book = journal ?? DiscoveryDecisions()
        for item in old {
            book.edited.removeValue(forKey: item.id)
            book.draftSelections?.removeValue(forKey: item.id)
            // Dismissing an extension also acknowledges its range on this device.
            if new.isEmpty, item.sources == [item.id], let tripID = acceptedTripID ?? item.extensionTripID {
                var observed = TripOrigin(item)
                if let previous = book.accepted?[item.id]?.observed ?? book.suppressed[item.id] {
                    observed.start = min(previous.start, observed.start)
                    observed.end = max(previous.end, observed.end)
                }
                if book.accepted == nil { book.accepted = [:] }
                book.accepted?[item.id] = AcceptedDiscovery(tripID: tripID, observed: observed)
            }
            for source in item.sources where book.suppressed[source] == nil {
                if item.id == source {
                    book.suppressed[source] = TripOrigin(item)
                } else if let original = raw.first(where: { $0.id == source }) {
                    book.suppressed[source] = TripOrigin(original)
                }
            }
        }
        for var item in new {
            guard item.start <= item.end, !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else {
                throw DiscoveryError.invalidDates
            }
            item.previews = []
            item.count = 0
            item.withoutLocation = 0
            book.edited[item.id] = item
            if let kept = selections[item.id], !kept.isEmpty {
                if book.draftSelections == nil { book.draftSelections = [:] }
                let available = kept.intersection(try assets(for: item).map(\.id))
                book.draftSelections?[item.id] = Set(available.map(photoKey))
            }
        }
        try saveJournal(book)
        return try progress()
    }

    // Random shelf IDs are persisted before any write. A retry after process death
    // reuses them without putting a Photos identifier or its hash into shared records.
    func reservation(for item: String, existing: UUID?, assetIDs: [String]) throws -> (UUID, [String: UUID]) {
        try directories()
        var book = journal ?? DiscoveryDecisions()
        let id = existing ?? book.tripIDs[item] ?? UUID()
        // Previewing a match must preserve the independent reservation for “A new trip”.
        if existing == nil { book.tripIDs[item] = id }
        var photos: [String: UUID] = [:]
        for asset in assetIDs {
            let digest = Data(SHA256.hash(data: Data((id.uuidString + "/" + asset).utf8))).base64EncodedString()
            let photo = book.photoIDs[digest] ?? UUID()
            book.photoIDs[digest] = photo
            photos[asset] = photo
        }
        try saveJournal(book)
        return (id, photos)
    }
}
