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
    @Published var images: [String: Set<String>] = [:]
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
        images = [:]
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

    func edit(_ old: [TripSuggestion], to new: [TripSuggestion]) async {
        guard let index else { return }
        do {
            apply(try await index.replace(old, with: new))
            for item in old { images[item.id] = nil }
        } catch { message = error.localizedDescription }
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
        let match = suggestions.first(where: trip.matches)
        return TripSuggestion(
            id: "shelf-" + trip.id.uuidString, title: trip.title, destination: trip.destination,
            start: start, end: max(start, trip.end ?? start), stops: match?.stops ?? [],
            count: 0, withoutLocation: 0, previews: [], sources: [])
    }

    func save(
        _ items: [TripSuggestion], matching: [String: UUID], repository: any TripRepository,
        contributionOnly: Bool = false
    ) async -> Bool {
        guard !saving, !items.isEmpty, let library, let index else { return false }
        saving = true
        defer { saving = false }
        var saved = 0
        do {
            for item in items {
                let approved = Array(images[item.id] ?? []).sorted()
                if !approved.isEmpty {
                    let candidates = try await index.assets(for: item)
                    guard Set(approved).isSubset(of: Set(candidates.map(\.id))) else {
                        throw DiscoveryError.accessChanged
                    }
                }
                let existing = matching[item.id]
                let (tripID, photoIDs) = try await index.reservation(
                    for: item.id, existing: existing, assetIDs: approved)
                let stage = FileManager.default.temporaryDirectory.appendingPathComponent(
                    UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(
                    at: stage, withIntermediateDirectories: true,
                    attributes: [.protectionKey: FileProtectionType.complete])
                defer { try? FileManager.default.removeItem(at: stage) }
                var contributions: [ApprovedTripPhoto] = []
                for asset in approved {
                    let bytes = try await PhotoTripLibrary.contribution(asset)
                    let id = photoIDs[asset]!
                    let display = stage.appendingPathComponent(id.uuidString)
                    let thumb = display.appendingPathExtension("thumb")
                    try bytes.display.write(to: display)
                    try bytes.thumbnail.write(to: thumb)
                    contributions.append(.init(id: id, displayURL: display, thumbnailURL: thumb))
                }
                guard self.library?.libraryID == library.libraryID else { throw DiscoveryError.changedIndex }
                if !approved.isEmpty {
                    guard TripPhotoAccess.current.readable,
                        PHAsset.fetchAssets(withLocalIdentifiers: approved, options: nil).count
                            == approved.count
                    else {
                        throw DiscoveryError.accessChanged
                    }
                }
                let input = ApprovedTrip(
                    id: tripID, useExisting: existing != nil, title: item.title,
                    destination: item.destination, start: item.start, end: item.end, photos: contributions)
                try await repository.saveDiscoveredTrip(input, in: library)
                if !contributionOnly { apply(try await index.replace([item], with: [])) }
                images[item.id] = nil
                selected.remove(item.id)
                saved += 1
            }
            message =
                contributionOnly
                ? "Selected photos added to this trip."
                : "\(saved == 1 ? "Trip" : "\(saved) trips") added to Our Library."
            return true
        } catch {
            message = (saved == 0 ? "" : "\(saved) trips saved. ") + error.localizedDescription
            return false
        }
    }
}
