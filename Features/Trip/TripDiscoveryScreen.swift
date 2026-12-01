import CoreData
import SwiftUI

struct DiscoveryInvitation: View {
    let find: () -> Void
    let later: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Private on this iPhone", systemImage: "lock").font(.subheadline).foregroundStyle(
                GalleryTheme.secondary)
            Text("Find my past trips").font(.system(.largeTitle, design: .serif)).foregroundStyle(
                GalleryTheme.ink)
            Text(
                "Use dates and places in your photos to find trips from any year. You choose the trip details and photos your partner sees in Our Library."
            )
            .font(.body).fixedSize(horizontal: false, vertical: true)
            Button("Find my past trips", action: find).buttonStyle(DiscoveryActionStyle())
                .accessibilityIdentifier("discovery.find")
            Button("Maybe later", action: later).frame(minHeight: 44).accessibilityIdentifier("discovery.later")
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(20)
        .background(GalleryTheme.surface, in: RoundedRectangle(cornerRadius: 16))
        .padding(.vertical, 16)
    }
}

struct DiscoveryActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(GalleryTheme.onAccent).background(
                GalleryTheme.accent.opacity(configuration.isPressed ? 0.8 : 1),
                in: RoundedRectangle(cornerRadius: 12))
    }
}

private enum DiscoverySheet: Identifiable {
    case edit(TripSuggestion)
    case manual
    case confirm([TripSuggestion])
    case split(TripSuggestion)
    case merge
    case contribution(TripSuggestion)
    var id: String {
        switch self {
        case .edit(let d): "edit" + d.id
        case .split(let d): "split" + d.id
        case .contribution(let d): "photos" + d.id
        case .manual: "manual"
        case .confirm: "confirm"
        case .merge: "merge"
        }
    }
}

struct TripDiscoveryScreen: View {
    @ObservedObject var discovery: PastTripDiscovery
    let library: ActiveLibraryContext
    let repository: any TripRepository
    let targetID: UUID?
    let onAdd: () -> Void
    @FetchRequest private var trips: FetchedResults<Trip>
    @State private var sheet: DiscoverySheet?

    init(
        discovery: PastTripDiscovery, library: ActiveLibraryContext, dependencies: AppDependencies,
        targetID: UUID?, onAdd: @escaping () -> Void
    ) {
        self.discovery = discovery
        self.library = library
        repository = dependencies.tripRepository
        self.targetID = targetID
        self.onAdd = onAdd
        _trips = FetchRequest(
            fetchRequest: LibraryFetchRequestFactory.trips(
                for: library, persistenceController: dependencies.persistenceController))
    }
    private var shelf: [ShelfTripMatch] { trips.compactMap(ShelfTripMatch.init) }
    private var chosen: [TripSuggestion] { discovery.suggestions.filter { discovery.selected.contains($0.id) } }
    private var years: [Int] { Array(Set(discovery.suggestions.map { TripDay.year($0.start) })).sorted(by: >) }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 9) {
                        Label("Private on this iPhone", systemImage: "lock").font(.subheadline).foregroundStyle(
                            GalleryTheme.secondary)
                        Text(targetID == nil ? "Past trips" : "Find trip photos").font(
                            .system(.largeTitle, design: .serif)
                        ).bold()
                        Text(
                            targetID == nil
                                ? "Review the trips in your photos. Only what you add goes into Our Library."
                                : "Choose photos from this iPhone to add to your shared trip."
                        )
                        .foregroundStyle(GalleryTheme.secondary)
                    }
                    accessSection
                    if let targetID, let target = shelf.first(where: { $0.id == targetID }) {
                        if let draft = discovery.linkedDraft(target), discovery.access.readable {
                            Text(target.title).font(.system(.title2, design: .serif))
                            Text(draft.dateRange).font(.subheadline)
                            Button("Choose matching photos") { sheet = .contribution(draft) }.buttonStyle(
                                DiscoveryActionStyle())
                        } else if target.start == nil {
                            Text("Add dates to this trip to find matching photos.").foregroundStyle(
                                GalleryTheme.secondary)
                        }
                    } else if targetID == nil {
                        if !years.isEmpty {
                            HStack {
                                Text("Timeline").font(.headline)
                                Spacer()
                                Menu("Jump to year", systemImage: "calendar") {
                                    ForEach(years, id: \.self) { year in
                                        Button(String(year)) { scroll.scrollTo(year, anchor: .top) }
                                    }
                                }.font(.subheadline)
                            }
                        }
                        ForEach(years, id: \.self) { year in
                            Text(String(year)).font(.system(.title2, design: .serif)).bold()
                                .accessibilityAddTraits(.isHeader).id(year)
                            ForEach(discovery.suggestions.filter { TripDay.year($0.start) == year }) { card in
                                suggestion(card)
                            }
                        }
                        if discovery.ready && !discovery.scanning && discovery.suggestions.isEmpty
                            && discovery.access.readable
                        {
                            Text("No more suggested trips").font(.system(.title2, design: .serif))
                            Text("You can add a missed trip or return after adding photos.").foregroundStyle(
                                GalleryTheme.secondary)
                        }
                        Button("Add a missed trip", systemImage: "calendar.badge.plus") { sheet = .manual }
                            .frame(minHeight: 44).accessibilityIdentifier("discovery.manual")
                        Link(
                            "Place names by GeoNames · CC BY 4.0",
                            destination: URL(string: "https://www.geonames.org/export/")!
                        )
                        .font(.caption).foregroundStyle(GalleryTheme.secondary)
                    }
                }.padding(.horizontal, 20).padding(.vertical, 12).frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
            }
        }
        .foregroundStyle(GalleryTheme.ink).tint(GalleryTheme.accent).background {
            GalleryTheme.canvas.ignoresSafeArea()
        }
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: onAdd) { Label("Add souvenir", systemImage: "plus") }.accessibilityLabel(
                    "Add souvenir")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !chosen.isEmpty && targetID == nil {
                VStack(spacing: 5) {
                    if chosen.count > 1 && chosen.allSatisfy({ $0.extensionTripID == nil }) {
                        Button("Merge into one itinerary") { sheet = .merge }.font(.subheadline)
                    }
                    Button("Review \(chosen.count) selected \(chosen.count == 1 ? "trip" : "trips")") {
                        sheet = .confirm(chosen)
                    }
                    .buttonStyle(DiscoveryActionStyle()).accessibilityIdentifier("discovery.review")
                }.padding(.horizontal, 20).padding(.vertical, 8).background(GalleryTheme.canvas)
            }
        }
        .onChange(of: discovery.revision) { _, _ in sheet = nil }
        .task(id: Set(shelf.map(\.id))) { await discovery.recoverAcceptedTrips(on: Set(shelf.map(\.id))) }
        .sheet(item: $sheet) { entry in
            NavigationStack {
                switch entry {
                case .edit(let item):
                    DiscoveryEditor(
                        item: item, discovery: discovery, isNew: false, close: { sheet = nil },
                        split: { sheet = .split(item) })
                case .manual:
                    let today = TripDay.number(.now, at: nil, zone: TimeZone.autoupdatingCurrent.identifier)
                    DiscoveryEditor(
                        item: TripSuggestion(
                            id: UUID().uuidString, title: "", destination: "", start: today, end: today,
                            stops: [], count: 0, withoutLocation: 0, previews: [], sources: []),
                        discovery: discovery, isNew: true, close: { sheet = nil }, split: {})
                case .split(let item): DiscoverySplit(item: item, discovery: discovery) { sheet = nil }
                case .merge:
                    List {
                        Section("One private itinerary") {
                            ForEach(chosen) { Text($0.title + " · " + $0.dateRange) }
                            Button("Merge selected trips") {
                                Task {
                                    await merge()
                                    sheet = nil
                                }
                            }
                        }
                    }.navigationTitle("Merge trips")
                case .confirm(let items):
                    DiscoveryConfirmation(
                        items: items, shelf: shelf, discovery: discovery, repository: repository
                    ) { sheet = nil }
                case .contribution(let item):
                    DiscoveryPhotoChooser(item: item, discovery: discovery)
                        .safeAreaInset(edge: .bottom) {
                            if let targetID {
                                NavigationLink("Review selected photos") {
                                    DiscoveryConfirmation(items: [item], shelf: shelf, discovery: discovery,
                                                          repository: repository, fixedTripID: targetID) { sheet = nil }
                                }
                                .buttonStyle(DiscoveryActionStyle()).padding()
                                .disabled(discovery.selectedPhotos(for: item.id).isEmpty)
                            }
                        }
                }
            }.tint(GalleryTheme.accent).interactiveDismissDisabled(discovery.saving)
                .alert(
                    "Past trips",
                    isPresented: Binding(
                        get: { discovery.message != nil && sheet != nil },
                        set: { if !$0 { discovery.message = nil } })
                ) {
                    Button("OK") { discovery.message = nil }
                } message: {
                    Text(discovery.message ?? "")
                }
        }
        .alert(
            "Past trips",
            isPresented: Binding(
                get: { discovery.message != nil && sheet == nil }, set: { if !$0 { discovery.message = nil } })
        ) {
            Button("OK") { discovery.message = nil }
        } message: {
            Text(discovery.message ?? "")
        }
    }

    @ViewBuilder private var accessSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            switch discovery.access {
            case .full, .limited:
                let count = discovery.scanning ? discovery.total : discovery.scanned
                let unit = count == 1 ? "photo" : "photos"
                HStack {
                    Label(
                        discovery.access == .limited ? "Selected photos only" : "All photos",
                        systemImage: "photo.on.rectangle")
                    Spacer()
                    if discovery.scanning {
                        ProgressView().accessibilityLabel("Scanning")
                    } else {
                        Button("Rescan", systemImage: "arrow.clockwise") { discovery.refresh() }.font(
                            .subheadline)
                    }
                }
                if discovery.total > 0 {
                    ProgressView(value: Double(discovery.scanned), total: Double(discovery.total)).tint(
                        GalleryTheme.accent)
                }
                Text(
                    discovery.scanning
                        ? "Checked \(discovery.scanned) of \(discovery.total) \(unit). You can leave and come back."
                        : "\(discovery.scanned) \(unit) checked on this iPhone."
                )
                .font(.footnote).foregroundStyle(GalleryTheme.secondary).accessibilityIdentifier(
                    "discovery.progress")
                if discovery.access == .limited {
                    Button("Manage selected photos") { discovery.manageSelection() }
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        Link("Photos settings", destination: url)
                    }
                }
            case .undecided:
                Text("Photos access").font(.headline)
                Text(
                    "Use photo dates and available locations to find trips across every year. You can also enter a trip by hand."
                )
                .font(.subheadline)
                Button("Find my past trips") { Task { await discovery.begin(library) } }.buttonStyle(
                    DiscoveryActionStyle())
            case .denied, .restricted:
                Text(discovery.access == .restricted ? "Photos access is restricted" : "Photos access is off")
                    .font(.headline)
                Text("You can enter trips by hand and use Add to pick a souvenir photo.").font(.subheadline)
                if discovery.access == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open Settings", destination: url)
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(
            GalleryTheme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func suggestion(_ card: TripSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if let id = card.extensionTripID, let trip = shelf.first(where: { $0.id == id }) {
                Text("Proposed extension to \(trip.title)").font(.subheadline.weight(.semibold))
            }
            HStack(alignment: .top) {
                Button {
                    sheet = .edit(card)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.title).font(.system(.title3, design: .serif)).bold()
                        Text(card.dateRange).font(.subheadline).foregroundStyle(GalleryTheme.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).accessibilityIdentifier("discovery.edit." + card.id)
                Button {
                    if !discovery.selected.insert(card.id).inserted { discovery.selected.remove(card.id) }
                } label: {
                    Image(systemName: discovery.selected.contains(card.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title2).frame(width: 44, height: 44)
                }.accessibilityLabel(
                    (discovery.selected.contains(card.id) ? "Deselect " : "Select ") + card.title)
            }
            if !card.previews.isEmpty {
                Button {
                    sheet = .edit(card)
                } label: {
                    HStack(spacing: 5) {
                        ForEach(card.previews, id: \.self) { id in
                            DiscoveryThumbnail(id: id).frame(maxWidth: .infinity)
                        }
                    }
                    .frame(height: 86).clipped().contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Review \(card.title)")
            }
            Text(
                "\(card.count) \(card.count == 1 ? "photo" : "photos")"
                    + (card.withoutLocation > 0 ? " · \(card.withoutLocation) dated without a location" : "")
            )
            .font(.caption).foregroundStyle(GalleryTheme.secondary)
            Divider().overlay(GalleryTheme.rule)
        }
    }

    private func merge() async {
        let input = chosen.sorted { $0.start < $1.start }
        guard var result = input.first, input.count > 1 else { return }
        result.id = UUID().uuidString
        result.end = input.map(\.end).max()!
        result.title = input.map(\.title).joined(separator: " & ")
        result.destination = input.map(\.destination).joined(separator: " · ")
        result.stops = input.flatMap(\.stops)
        result.sources = Set(input.flatMap(\.sources))
        await discovery.edit(input, to: [result])
    }
}

private struct DiscoveryThumbnail: View {
    let id: String
    @State private var image: UIImage?
    var body: some View {
        Rectangle().fill(GalleryTheme.surface)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(GalleryTheme.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7)).allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: id) {
                image = nil
                if let loaded = try? await PhotoTripLibrary.image(id, pixels: 270), !Task.isCancelled {
                    image = loaded
                }
            }
    }
}

private struct DiscoveryEditor: View {
    let original: TripSuggestion
    @ObservedObject var discovery: PastTripDiscovery
    let isNew: Bool
    let close: () -> Void
    let split: () -> Void
    @State private var draft: TripSuggestion
    init(
        item: TripSuggestion, discovery: PastTripDiscovery, isNew: Bool, close: @escaping () -> Void,
        split: @escaping () -> Void
    ) {
        original = item
        _draft = State(initialValue: item)
        self.discovery = discovery
        self.isNew = isNew
        self.close = close
        self.split = split
    }
    var body: some View {
        Form {
            if draft.extensionTripID != nil {
                Section("Proposed extension") { Text(draft.dateRange) }
            } else {
                Section("Trip details") {
                    TextField("Trip name", text: $draft.title)
                    TextField("Destination", text: $draft.destination)
                    DatePicker("Start", selection: dayBinding($draft.start), displayedComponents: .date)
                    DatePicker(
                        "End", selection: dayBinding($draft.end), in: TripDay.date(draft.start)...,
                        displayedComponents: .date)
                }
            }
            if !isNew {
                Section("Photo evidence") {
                    Text(original.stops.map(\.name).joined(separator: " → "))
                    Text(
                        "\(original.count) photos during this period. \(original.withoutLocation) dated photos have no location."
                    )
                    if discovery.access.readable {
                        NavigationLink("Choose trip photos") {
                            DiscoveryPhotoChooser(item: draft, discovery: discovery)
                        }
                    }
                }
                Section {
                    if original.extensionTripID == nil && original.start < original.end { Button("Split trip by date", action: split) }
                    Button("Dismiss suggestion", role: .destructive) {
                        Task {
                            await discovery.edit([original], to: [])
                            close()
                        }
                    }
                }
            }
        }.scrollContentBackground(.hidden).background(GalleryTheme.canvas)
            .onChange(of: draft.start) { _, day in draft.end = max(draft.end, day) }
            .environment(\.timeZone, TripDay.calendar.timeZone)
            .navigationTitle(isNew ? "Add a missed trip" : "Review trip").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: close) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Keep draft") {
                        Task {
                            await discovery.edit(isNew ? [] : [original], to: [draft])
                            close()
                        }
                    }
                    .disabled(
                        draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || draft.end < draft.start)
                }
            }
    }
}

private func dayBinding(_ day: Binding<Int>) -> Binding<Date> {
    Binding(get: { TripDay.date(day.wrappedValue) }, set: { day.wrappedValue = TripDay.number($0, at: nil) })
}

private struct DiscoverySplit: View {
    let item: TripSuggestion
    @ObservedObject var discovery: PastTripDiscovery
    let close: () -> Void
    @State private var day: Int
    init(item: TripSuggestion, discovery: PastTripDiscovery, close: @escaping () -> Void) {
        self.item = item
        self.discovery = discovery
        self.close = close
        _day = State(initialValue: item.start + max(1, (item.end - item.start) / 2))
    }
    var body: some View {
        Form {
            DatePicker(
                "Second trip starts", selection: dayBinding($day),
                in: TripDay.date(item.start + 1)...TripDay.date(item.end), displayedComponents: .date)
            Button("Split into two trips") {
                var first = item
                var second = item
                first.id = UUID().uuidString
                second.id = UUID().uuidString
                first.end = day - 1
                second.start = day
                Task {
                    await discovery.edit([item], to: [first, second])
                    close()
                }
            }
        }.environment(\.timeZone, TripDay.calendar.timeZone).navigationTitle("Split trip")
    }
}

private struct DiscoveryPhotoChooser: View {
    let item: TripSuggestion
    @ObservedObject var discovery: PastTripDiscovery
    @State private var assets: [DiscoveryAsset] = []
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(item.dateRange).font(.subheadline)
                Text(
                    "Choose any photos to share, or keep the trip without photos. Each selected image will be stored with the trip."
                )
                if assets.isEmpty {
                    Text(
                        discovery.scanning
                            ? "Checking photos from these dates…" : "No matching photos are available."
                    ).foregroundStyle(GalleryTheme.secondary)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 90))], spacing: 6) {
                    ForEach(assets) { asset in
                        Button {
                            discovery.togglePhoto(asset.id, for: item.id)
                        } label: {
                            DiscoveryThumbnail(id: asset.id).aspectRatio(1, contentMode: .fit)
                                .overlay(alignment: .topTrailing) {
                                    Image(
                                        systemName: discovery.selectedPhotos(for: item.id).contains(asset.id)
                                            ? "checkmark.circle.fill" : "circle"
                                    )
                                    .font(.title3).foregroundStyle(.white, GalleryTheme.accent).shadow(
                                        radius: 2
                                    ).padding(5)
                                }
                                .contentShape(Rectangle())
                        }.accessibilityLabel(
                            "Photo from "
                                + (asset.date?.formatted(date: .abbreviated, time: .shortened) ?? "this trip")
                        )
                        .accessibilityAddTraits(
                            discovery.selectedPhotos(for: item.id).contains(asset.id) ? .isSelected : []
                        )
                        .accessibilityIdentifier("discovery.photo")
                    }
                }
            }.padding()
        }.background(GalleryTheme.canvas).navigationTitle("Choose trip photos").navigationBarTitleDisplayMode(
            .inline
        )
        .task(id: discovery.scanned) { assets = await discovery.assets(for: item) }
    }
}

private struct DiscoveryConfirmation: View {
    let items: [TripSuggestion]
    let shelf: [ShelfTripMatch]
    @ObservedObject var discovery: PastTripDiscovery
    let repository: any TripRepository
    let fixedTripID: UUID?
    let close: () -> Void

    @State private var chosen: [String: DiscoveryTripTarget] = [:]
    @State private var review: PreparedTripReview?
    @State private var loadError: String?
    @State private var attempt = 0

    init(items: [TripSuggestion], shelf: [ShelfTripMatch], discovery: PastTripDiscovery,
         repository: any TripRepository, fixedTripID: UUID? = nil, close: @escaping () -> Void) {
        self.items = items
        self.shelf = shelf
        self.discovery = discovery
        self.repository = repository
        self.fixedTripID = fixedTripID
        self.close = close
    }

    private func target(for item: TripSuggestion) -> DiscoveryTripTarget {
        if let id = fixedTripID ?? item.extensionTripID { return .existing(id) }
        if case let .existing(id) = chosen[item.id], !shelf.contains(where: { $0.id == id && $0.overlaps(item) }) { return .choose }
        return chosen[item.id] ?? .suggested(for: item, among: shelf)
    }

    private var selections: [DiscoverySelection] {
        items.compactMap { item in
            let id: UUID?
            switch target(for: item) {
            case .choose: return nil
            case .existing(let existing): id = existing
            case .newTrip: id = nil
            }
            return DiscoverySelection(item: item, tripID: id, photos: discovery.selectedPhotos(for: item.id),
                                      tripRevision: shelf.first { $0.id == id }?.updatedAt)
        }
    }

    private var currentReview: PreparedTripReview? {
        guard let review, review.entries.map(\.selection) == selections else { return nil }
        return review
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Review for Our Library").font(.system(.largeTitle, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Text("Your partner sees the saved trip details and the photos you add. Your other photos and suggestions stay private.")
                    .foregroundStyle(GalleryTheme.secondary)
                ForEach(items) { item in tripSection(item) }
            }
            .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(GalleryTheme.ink)
        .background(GalleryTheme.canvas)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if fixedTripID == nil {
                ToolbarItem(placement: .cancellationAction) { Button("Back", action: close).disabled(discovery.saving) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if selections.count != items.count {
                    Text("Choose where to save each trip.").font(.subheadline).frame(minHeight: 46)
                } else if let loadError {
                    Text(loadError).font(.footnote).foregroundStyle(GalleryTheme.ink)
                    Button("Try again") { attempt += 1 }
                } else if let ready = currentReview {
                    Button(ready.changes.count == 1 ? ready.changes[0].action : "Confirm \(ready.changes.count) selections") {
                        Task {
                            if await discovery.save(ready, repository: repository, contributionOnly: fixedTripID != nil) {
                                close()
                            } else {
                                attempt += 1
                            }
                        }
                    }
                    .buttonStyle(DiscoveryActionStyle()).disabled(discovery.saving || ready.changes.isEmpty)
                    .accessibilityIdentifier("discovery.confirm")
                } else {
                    ProgressView("Preparing your review…").frame(minHeight: 46)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 8).frame(maxWidth: .infinity)
            .background(GalleryTheme.canvas)
        }
        .disabled(discovery.saving)
        .task(id: ReviewRequest(selections: selections, attempt: attempt)) {
            guard !discovery.saving else { return }
            review = nil
            loadError = nil
            guard selections.count == items.count else { return }
            do {
                let prepared = try await discovery.prepareReview(selections, repository: repository)
                if !Task.isCancelled { review = prepared }
            } catch {
                if !Task.isCancelled { loadError = error.localizedDescription }
            }
        }
    }

    private struct ReviewRequest: Equatable {
        let selections: [DiscoverySelection]
        let attempt: Int
    }

    @ViewBuilder private func tripSection(_ item: TripSuggestion) -> some View {
        let matches = shelf.filter { $0.overlaps(item) }
        let target = target(for: item)
        let existing = shelf.first { target == .existing($0.id) }
        let count = discovery.selectedPhotos(for: item.id).count
        let index = currentReview?.entries.firstIndex { $0.selection.item.id == item.id }

        VStack(alignment: .leading, spacing: 12) {
            Divider().overlay(GalleryTheme.rule)
            Text(existing?.title ?? item.title).font(.system(.title2, design: .serif, weight: .medium))
                .accessibilityAddTraits(.isHeader)
            if fixedTripID == nil && item.extensionTripID == nil && !matches.isEmpty {
                Picker("Save to", selection: Binding(get: { target }, set: { chosen[item.id] = $0 })) {
                    Text("Choose a trip").tag(DiscoveryTripTarget.choose)
                    Text("A new trip").tag(DiscoveryTripTarget.newTrip)
                    ForEach(matches) { Text($0.title).tag(DiscoveryTripTarget.existing($0.id)) }
                }
                .pickerStyle(.menu).accessibilityIdentifier("discovery.destination")
            }
            let destination = existing?.destination ?? item.destination
            if !destination.isEmpty { Text(destination).font(.subheadline) }
            if let existing {
                if item.extensionTripID != nil {
                    if let start = existing.start { Text("Saved dates: " + TripDay.range(start, existing.end ?? start)).font(.subheadline) }
                    Text("Proposed dates: " + TripDay.range(min(existing.start ?? item.start, item.start),
                                                           max(existing.end ?? item.end, item.end))).font(.subheadline.weight(.semibold))
                    Text(item.stops.map(\.name).joined(separator: " → ")).font(.subheadline)
                } else {
                    if let start = existing.start { Text(TripDay.range(start, existing.end ?? start)).font(.subheadline) }
                    Text("Your shared trip details stay as saved.").font(.footnote).foregroundStyle(GalleryTheme.secondary)
                }
            } else {
                Text(item.dateRange).font(.subheadline)
            }

            NavigationLink {
                DiscoveryPhotoChooser(item: item, discovery: discovery)
            } label: {
                HStack {
                    Text("Trip photos").font(.headline)
                    Spacer()
                    Text("\(count) selected").font(.subheadline)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 14).frame(minHeight: 46)
                .background(GalleryTheme.surface, in: RoundedRectangle(cornerRadius: 10))
            }
            .accessibilityLabel("Trip photos, \(count) selected")
            if let ready = currentReview, let index {
                let photos = ready.entries[index].input.photos
                if !photos.isEmpty {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 6) {
                            ForEach(photos, id: \.id) { photo in
                                if let image = UIImage(contentsOfFile: photo.thumbnailURL.path) {
                                    Image(uiImage: image).resizable().scaledToFill().frame(width: 76, height: 76)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Selected trip photos, \(photos.count)")
                    .accessibilityIdentifier("discovery.selectedPhotos")
                }
                if items.count > 1 { Text(ready.changes[index].action).font(.subheadline.weight(.semibold)) }
            }
        }
    }
}
