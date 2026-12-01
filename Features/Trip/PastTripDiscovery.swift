import Photos
import PhotosUI
import SwiftUI

@MainActor
final class PastTripDiscovery: ObservableObject {
    @Published private(set) var access: TripPhotoAccess = .undecided
    @Published private(set) var suggestions: [TripSuggestion] = []
    @Published private(set) var scanned = 0
    @Published private(set) var total = 0
    @Published private(set) var scanning = false
    @Published private(set) var saving = false
    @Published private(set) var ready = false
    @Published private(set) var revision = UUID()
    @Published var message: String?
    @Published var selected = Set<String>()
    @Published private var imageChoices: [String: Set<String>] = [:]
    @Published private var draftChoices: [String: Set<String>] = [:]
    private let photos = PhotoTripLibrary()
    private var index: TripDiscoveryIndex?
    private var library: ActiveLibraryContext?
    private var job: Task<Void, Never>?
    private var observer: TripPhotoChanges?
    private var run = UUID()
    private var inventory: PhotoInventory?
    private var backgroundTime = UIBackgroundTaskIdentifier.invalid
    private var optKey: String? { library.map { "pastTrips.enabled.\($0.libraryID)" } }
    private var optedIn: Bool { optKey.map { UserDefaults.standard.bool(forKey: $0) } ?? false }

    func bind(_ value: ActiveLibraryContext) {
        if library?.libraryID == value.libraryID, library?.storeScope == value.storeScope { return }
        stop()
        resetPrivateUI()
        library = value
        index = TripDiscoveryIndex(root: TripDiscoveryIndex.directory(libraryID: value.libraryID))
        if optedIn {
            refresh()
        } else if let index {
            let ticket = run
            job = Task {
                do {
                    let local = try await index.progress()
                    if run == ticket { apply(local) }
                } catch { if run == ticket { message = error.localizedDescription } }
            }
        }
    }

    func begin(_ value: ActiveLibraryContext) async {
        bind(value)
        if let optKey { UserDefaults.standard.set(true, forKey: optKey) }
        if TripPhotoAccess.current == .undecided {
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        }
        refresh()
    }

    func scene(_ phase: ScenePhase) {
        guard optedIn else { return }
        if phase == .active {
            endBackgroundTime()
            refresh()
        }
        if phase == .background, scanning, backgroundTime == .invalid {
            backgroundTime = UIApplication.shared.beginBackgroundTask(withName: "Checkpoint past trips") {
                [weak self] in
                Task { @MainActor in
                    self?.stop()
                    self?.endBackgroundTime()
                }
            }
        }
    }

    private func endBackgroundTime() {
        guard backgroundTime != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTime)
        backgroundTime = .invalid
    }

    private func stop() {
        run = UUID()
        job?.cancel()
        job = nil
        scanning = false
    }

    private func resetPrivateUI() {
        suggestions = []
        selected = []
        imageChoices = [:]
        draftChoices = [:]
        inventory = nil
        scanned = 0
        total = 0
        ready = false
        revision = UUID()
    }

    func refresh() {
        guard optedIn, let index else { return }
        stop()
        let ticket = run
        let status = TripPhotoAccess.current
        if access != status || status == .limited { resetPrivateUI() }
        access = status
        guard status.readable else {
            resetPrivateUI()
            if let observer {
                PHPhotoLibrary.shared().unregisterChangeObserver(observer)
                self.observer = nil
            }
            job = Task {
                do {
                    await photos.clear()
                    try await index.purgeMetadata()
                    let result = try await index.progress()
                    if run == ticket {
                        apply(result)
                        ready = true
                    }
                } catch { if run == ticket { message = error.localizedDescription } }
            }
            return
        }
        if observer == nil {
            let change = TripPhotoChanges { [weak self] in Task { @MainActor in self?.photosChanged() } }
            observer = change
            PHPhotoLibrary.shared().register(change)
        }
        scanning = true
        job = Task {
            defer {
                if run == ticket {
                    scanning = false
                    endBackgroundTime()
                }
            }
            do {
                let snapshot = try await photos.inventory()
                try check(ticket)
                if let inventory, inventory != snapshot { resetPrivateUI() }
                inventory = snapshot
                var progress = try await index.prepare(snapshot)
                if let anchor = try await index.lastCommittedAsset(),
                    !(await photos.hasAsset(anchor.id, at: anchor.offset))
                {
                    try check(ticket)
                    try await index.purgeMetadata()
                    progress = try await index.prepare(snapshot)
                }
                try check(ticket)
                apply(progress)
                ready = true
                while progress.consumed < snapshot.count {
                    let start = progress.consumed
                    #if DEBUG && targetEnvironment(simulator) && SOUVIESHELF_LOCAL_REHEARSAL
                        // Pace the small synthetic library to exercise an actual process interruption.
                        let paced = ProcessInfo.processInfo.arguments.contains("-PaceDiscoveryRehearsal")
                        if paced { try await Task.sleep(for: .milliseconds(650)) }
                        let batchSize = paced ? 4 : 256
                    #else
                        let batchSize = 256
                    #endif
                    let page = try await photos.batch(from: start, inventory: snapshot, size: batchSize)
                    try check(ticket)
                    // Commit each side of a December/January boundary. Recognition still
                    // uses neighbouring days on both sides of the checkpoint.
                    for part in Self.yearSlices(page) {
                        progress = try await index.append(part, at: progress.consumed, inventory: snapshot)
                        try check(ticket)
                        apply(progress)
                        await Task.yield()
                    }
                }
            } catch is CancellationError {} catch { if run == ticket { message = error.localizedDescription } }
        }
    }

    private func photosChanged() {
        resetPrivateUI()
        refresh()
    }

    private func check(_ ticket: UUID) throws {
        try Task.checkCancellation()
        if ticket != run { throw CancellationError() }
    }

    nonisolated static func yearSlices(_ page: [DiscoveryAsset]) -> [[DiscoveryAsset]] {
        var slices: [[DiscoveryAsset]] = []
        var year: Int?
        for asset in page {
            let y = asset.date.map { TripDay.calendar.component(.year, from: $0) }
            if slices.isEmpty || y != year {
                slices.append([])
                year = y
            }
            slices[slices.count - 1].append(asset)
        }
        return slices
    }

    private func apply(_ value: DiscoveryProgress) {
        scanned = value.consumed
        total = value.total
        suggestions = value.suggestions
        draftChoices = value.draftSelections
        selected.formIntersection(Set(suggestions.map(\.id)))
    }

    func manageSelection() {
        guard TripPhotoAccess.current == .limited,
            let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: {
                $0.activationState == .foregroundActive
            }),
            var controller = scene.keyWindow?.rootViewController
        else { return }
        while let presented = controller.presentedViewController { controller = presented }
        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: controller) { [weak self] _ in
            Task { @MainActor in self?.photosChanged() }
        }
    }

    func recoverAcceptedTrips(on shelf: Set<UUID>) async {
        guard let index else { return }
        do {
            if let update = try await index.recoverAcceptedTrips(on: shelf), self.index === index,
               access.readable, access == TripPhotoAccess.current {
                apply(update)
            }
        } catch { message = error.localizedDescription }
    }

    func edit(_ old: [TripSuggestion], to new: [TripSuggestion]) async {
        guard let index else { return }
        do {
            let kept = Dictionary(uniqueKeysWithValues: new.map { ($0.id, selectedPhotos(for: $0.id)) })
            apply(try await index.replace(old, with: new, keeping: kept))
            for item in old { imageChoices[item.id] = nil }
        } catch { message = error.localizedDescription }
    }

    func selectedPhotos(for id: String) -> Set<String> {
        imageChoices[id] ?? draftChoices[id] ?? []
    }

    func togglePhoto(_ asset: String, for id: String) {
        var choice = selectedPhotos(for: id)
        if !choice.insert(asset).inserted { choice.remove(asset) }
        imageChoices[id] = choice
    }

    func assets(for item: TripSuggestion) async -> [DiscoveryAsset] {
        guard access.readable, access == TripPhotoAccess.current, let index else { return [] }
        do { return try await index.assets(for: item) } catch {
            message = error.localizedDescription
            return []
        }
    }

    func linkedDraft(_ trip: ShelfTripMatch) -> TripSuggestion? {
        guard let start = trip.start else { return nil }
        let stops = suggestions.filter(trip.matches).flatMap(\.stops)
        return TripSuggestion(
            id: "shelf-" + trip.id.uuidString, title: trip.title, destination: trip.destination,
            start: start, end: max(start, trip.end ?? start), stops: stops,
            count: 0, withoutLocation: 0, previews: [], sources: [])
    }

    func prepareReview(_ selections: [DiscoverySelection], repository: any TripRepository) async throws -> PreparedTripReview {
        guard let library, let index else { throw DiscoveryError.changedIndex }
        let version = revision
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        do {
            var entries: [PreparedTripReview.Entry] = []
            var files: [String: (display: URL, thumbnail: URL)] = [:]
            for selection in selections {
                try Task.checkCancellation()
                let item = selection.item
                if let target = item.extensionTripID, selection.tripID != target { throw DiscoveryError.missingMatch }
                var ordered: [String] = []
                if !selection.photos.isEmpty {
                    ordered = try await index.assets(for: item).map(\.id).filter(selection.photos.contains)
                    guard ordered.count == selection.photos.count else { throw DiscoveryError.accessChanged }
                }
                let (tripID, ids) = try await index.reservation(for: item.id, existing: selection.tripID, assetIDs: ordered)
                var photos: [ApprovedTripPhoto] = []
                for asset in ordered {
                    guard let id = ids[asset] else { throw DiscoveryError.changedIndex }
                    let file: (display: URL, thumbnail: URL)
                    if let staged = files[asset] {
                        file = staged
                    } else {
                        let bytes = try await PhotoTripLibrary.contribution(asset)
                        let display = folder.appendingPathComponent(UUID().uuidString)
                        let thumbnail = display.appendingPathExtension("thumb")
                        try bytes.display.write(to: display)
                        try bytes.thumbnail.write(to: thumbnail)
                        file = (display, thumbnail)
                        files[asset] = file
                    }
                    photos.append(ApprovedTripPhoto(id: id, displayURL: file.display, thumbnailURL: file.thumbnail))
                }
                let input = ApprovedTrip(id: tripID, useExisting: selection.tripID != nil, title: item.title,
                                         destination: item.destination, start: item.start, end: item.end, photos: photos,
                                         extendsDates: item.extensionTripID != nil)
                entries.append(.init(selection: selection, orderedPhotos: ordered, input: input))
            }
            let changes = try await repository.reviewDiscoveredTrips(entries.map(\.input), in: library)
            try Task.checkCancellation()
            guard version == revision else { throw DiscoveryError.accessChanged }
            return PreparedTripReview(entries: entries, changes: changes, library: library, revision: version, folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    func save(_ review: PreparedTripReview, repository: any TripRepository, contributionOnly: Bool) async -> Bool {
        guard !saving, !review.entries.isEmpty, let library, let index else { return false }
        saving = true
        defer { saving = false }
        var receipts: [String] = []
        do {
            for (entry, reviewed) in zip(review.entries, review.changes) {
                guard self.library?.libraryID == review.library.libraryID,
                      self.library?.storeScope == review.library.storeScope, revision == review.revision
                else { throw DiscoveryError.changedIndex }
                let item = entry.selection.item
                guard selectedPhotos(for: item.id) == entry.selection.photos else { throw DiscoveryError.accessChanged }
                if !entry.orderedPhotos.isEmpty {
                    guard TripPhotoAccess.current.readable,
                          PHAsset.fetchAssets(withLocalIdentifiers: entry.orderedPhotos, options: nil).count == entry.orderedPhotos.count
                    else { throw DiscoveryError.accessChanged }
                }
                let change = try await repository.saveDiscoveredTrip(entry.input, in: library, reviewed: reviewed)
                receipts.append(change.receipt)
                if !contributionOnly { apply(try await index.replace([item], with: [], acceptedTripID: entry.input.id)) }
                imageChoices[item.id] = nil
                selected.remove(item.id)
            }
            message = receipts.joined(separator: "\n")
            return true
        } catch {
            message = (receipts + [error.localizedDescription]).joined(separator: "\n")
            return false
        }
    }
}

struct DiscoverySelection: Equatable {
    let item: TripSuggestion
    let tripID: UUID?
    let photos: Set<String>
    let tripRevision: Date?
}

/// Holds only the explicitly selected, sanitized images for the lifetime of the review sheet.
final class PreparedTripReview {
    struct Entry {
        let selection: DiscoverySelection
        let orderedPhotos: [String]
        let input: ApprovedTrip
    }
    let entries: [Entry]
    let changes: [DiscoveredTripChange]
    let library: ActiveLibraryContext
    let revision: UUID
    private let folder: URL

    init(entries: [Entry], changes: [DiscoveredTripChange], library: ActiveLibraryContext, revision: UUID, folder: URL) {
        self.entries = entries
        self.changes = changes
        self.library = library
        self.revision = revision
        self.folder = folder
    }

    deinit { try? FileManager.default.removeItem(at: folder) }
}
