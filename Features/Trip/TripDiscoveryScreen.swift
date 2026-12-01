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
    case manual, confirm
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
                    if chosen.count > 1 {
                        Button("Merge into one itinerary") { sheet = .merge }.font(.subheadline)
                    }
                    Button("Review \(chosen.count) selected \(chosen.count == 1 ? "trip" : "trips")") {
                        sheet = .confirm
                    }
                    .buttonStyle(DiscoveryActionStyle()).accessibilityIdentifier("discovery.review")
                }.padding(.horizontal, 20).padding(.vertical, 8).background(GalleryTheme.canvas)
            }
        }
        .onChange(of: discovery.revision) { _, _ in sheet = nil }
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
                case .confirm:
                    DiscoveryConfirmation(
                        items: chosen, shelf: shelf, discovery: discovery, repository: repository
                    ) { sheet = nil }
                case .contribution(let item):
                    DiscoveryPhotoChooser(item: item, discovery: discovery)
                        .safeAreaInset(edge: .bottom) {
                            Button("Add selected photos to Our Library") {
                                Task {
                                    if await discovery.save(
                                        [item], matching: [item.id: targetID!], repository: repository,
                                        contributionOnly: true)
                                    {
                                        sheet = nil
                                    }
                                }
                            }.buttonStyle(DiscoveryActionStyle()).padding().disabled(
                                discovery.saving || (discovery.images[item.id] ?? []).isEmpty)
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
            Section("Trip details") {
                TextField("Trip name", text: $draft.title)
                TextField("Destination", text: $draft.destination)
                DatePicker("Start", selection: dayBinding($draft.start), displayedComponents: .date)
                DatePicker(
                    "End", selection: dayBinding($draft.end), in: TripDay.date(draft.start)...,
                    displayedComponents: .date)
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
                    if original.start < original.end { Button("Split trip by date", action: split) }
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
                            var choice = discovery.images[item.id] ?? []
                            if !choice.insert(asset.id).inserted { choice.remove(asset.id) }
                            discovery.images[item.id] = choice
                        } label: {
                            DiscoveryThumbnail(id: asset.id).aspectRatio(1, contentMode: .fit)
                                .overlay(alignment: .topTrailing) {
                                    Image(
                                        systemName: discovery.images[item.id]?.contains(asset.id) == true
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
                            discovery.images[item.id]?.contains(asset.id) == true ? .isSelected : []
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
    let close: () -> Void
    @State private var chosen: [String: UUID] = [:]
    @State private var initialized = false
    var body: some View {
        List {
            Section {
                Text(
                    "Your partner will see the saved trip details and the photos you select here. Suggestions and your Photos library stay private."
                )
            }
            ForEach(items) { item in
                Section {
                    let matches = shelf.filter { $0.matches(item) }
                    if !matches.isEmpty {
                        Picker(
                            "Save to",
                            selection: Binding<UUID?>(get: { chosen[item.id] }, set: { chosen[item.id] = $0 })
                        ) {
                            Text("A new trip").tag(Optional<UUID>.none)
                            ForEach(matches) { Text($0.title).tag(Optional($0.id)) }
                        }
                    }
                    if let id = chosen[item.id], let existing = shelf.first(where: { $0.id == id }) {
                        Text("Use the existing details for \(existing.title).").font(.subheadline)
                    } else {
                        Text(item.destination).font(.headline)
                        Text(item.dateRange)
                    }
                    NavigationLink {
                        DiscoveryPhotoChooser(item: item, discovery: discovery)
                    } label: {
                        LabeledContent(
                            "Trip photos", value: "\(discovery.images[item.id]?.count ?? 0) selected")
                    }
                } header: {
                    Text(item.title)
                }
            }
            Button("Add selected trips to Our Library") {
                Task { if await discovery.save(items, matching: chosen, repository: repository) { close() } }
            }.buttonStyle(DiscoveryActionStyle()).disabled(discovery.saving || items.isEmpty)
                .accessibilityIdentifier("discovery.confirm")
        }.scrollContentBackground(.hidden).background(GalleryTheme.canvas).navigationTitle(
            "Review for Our Library"
        ).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Back", action: close).disabled(discovery.saving)
                }
            }
            .onAppear {
                guard !initialized else { return }
                for item in items { chosen[item.id] = shelf.first(where: { $0.matches(item) })?.id }
                initialized = true
            }
    }
}
