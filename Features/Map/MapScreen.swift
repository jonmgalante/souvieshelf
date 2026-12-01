import CoreData
import MapKit
import SwiftUI

struct MapScreen: View {
    private let filterContext: MapFilterContext
    private let activeLibraryContext: ActiveLibraryContext
    private let onOpenRoute: (AppRoute) -> Void
    private let onAdd: (() -> Void)?
    private let isAddPresented: Bool

    @FetchRequest private var souvenirs: FetchedResults<Souvenir>
    @FetchRequest private var trips: FetchedResults<Trip>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedID: UUID?
    @State private var chooser: AtlasChooser?
    @State private var framing: AtlasFraming
    @State private var memory = AtlasCameraMemory()
    @State private var isVisible = false
    @State private var rotationPaused = false

    init(filterContext: MapFilterContext, activeLibraryContext: ActiveLibraryContext,
         mapRepository: any MapRepository, isAddPresented: Bool = false, onAdd: (() -> Void)? = nil, onOpenRoute: @escaping (AppRoute) -> Void) {
        self.filterContext = filterContext
        self.activeLibraryContext = activeLibraryContext
        self.onOpenRoute = onOpenRoute
        self.onAdd = onAdd
        self.isAddPresented = isAddPresented
        _framing = State(initialValue: AtlasFraming(target: filterContext.tripID == nil && filterContext.selectedPlace == nil ? .globe : .scope))
        _souvenirs = FetchRequest(fetchRequest: mapRepository.souvenirFetchRequest(for: filterContext, activeLibraryContext: activeLibraryContext))
        if let tripID = filterContext.tripID {
            _trips = FetchRequest(fetchRequest: mapRepository.tripFetchRequest(tripID: tripID, activeLibraryContext: activeLibraryContext))
        } else {
            let request = Trip.fetchRequest()
            request.sortDescriptors = [NSSortDescriptor(key: "id", ascending: true)]
            request.predicate = NSPredicate(value: false)
            _trips = FetchRequest(fetchRequest: request)
        }
    }

    private var world: Bool { filterContext.tripID == nil && filterContext.selectedPlace == nil }
    private var title: String {
        world ? "Souvenir Map" : MapPresentationLogic.contextTitle(for: filterContext, tripTitle: trips.first?.title)
    }
    private var scope: String { "\(activeLibraryContext.libraryID)/\(filterContext.identityKey)" }

    var body: some View {
        let records = souvenirs.compactMap(\.mapRecord)
        let entries = MapPresentationLogic.annotations(from: records, filterContext: filterContext)
        let groups = MapPinGroup.groups(for: entries)
        let countries = MapPresentationLogic.countryCount(from: records, in: filterContext)
        let selected = entries.first { $0.id == selectedID }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack { heading; Spacer(); addButton }
                    VStack(alignment: .leading, spacing: 4) { heading; addButton }
                }
                Text("\(countries) \(countries == 1 ? "country" : "countries") · \(entries.count) mapped \(entries.count == 1 ? "souvenir" : "souvenirs")")
                    .font(.subheadline).foregroundStyle(GalleryTheme.secondary)
                    .accessibilityIdentifier("atlas.summary")
            }
            .padding(.horizontal, 20).padding(.top, world ? 12 : 4).padding(.bottom, 10)
            line
            HStack(spacing: 4) {
                control("Zoom in", "plus.magnifyingglass", "atlas.zoomIn") { frame(.zoomIn) }
                control("Zoom out", "minus.magnifyingglass", "atlas.zoomOut") { frame(.zoomOut) }
                control(world ? "Show whole globe" : "Fit saved places", world ? "globe" : "scope", "atlas.reset") {
                    selectedID = nil
                    frame(world ? .globe : .scope)
                }
                if world && !reduceMotion && !voiceOver {
                    control(rotationPaused ? "Resume globe rotation" : "Pause globe rotation",
                            rotationPaused ? "play" : "pause", "atlas.rotation") { rotationPaused.toggle() }
                }
                Spacer(minLength: 0)
                Button { chooser = .all } label: {
                    Label("Places", systemImage: "list.bullet").font(.subheadline.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Browse mapped places").accessibilityIdentifier("atlas.places")
                .disabled(entries.isEmpty)
            }
            .padding(.horizontal, 16)
            line
            if world || !entries.isEmpty {
                GeometryReader { area in
                    // Orbital MapKit scales the earth to the height of its viewport.
                    // Give the whole sphere room across the short edge of an iPhone.
                    let globeHeight = min(area.size.height, area.size.width * 0.88)
                    let showPlaces = world && !groups.isEmpty && area.size.height - globeHeight >= 88
                    VStack(spacing: 0) {
                        SouvenirAtlas(groups: groups, scope: scope, isWorld: world, framing: framing,
                                      selected: selectedID, memory: memory,
                                      canRotate: AtlasRotation.enabled(visible: isVisible && !isAddPresented, active: scenePhase == .active,
                                          paused: rotationPaused, reduceMotion: reduceMotion, voiceOver: voiceOver,
                                          hasSelection: selected != nil || chooser != nil),
                                      onPick: { ids in pick(ids, entries: entries) }, onClear: { selectedID = nil })
                            .frame(height: showPlaces ? globeHeight : area.size.height)
                        if showPlaces {
                            savedPlaces(groups)
                        }
                    }
                }
            }
            if entries.isEmpty {
                let empty = MapPresentationLogic.emptyState(for: filterContext, tripTitle: trips.first?.title)
                VStack(alignment: .leading, spacing: 6) {
                    Text(empty.title).font(.system(.title3, design: .serif, weight: .medium))
                    Text(empty.message).font(.subheadline).foregroundStyle(GalleryTheme.secondary)
                }
                .padding(20)
                if !world { Spacer(minLength: 0) }
            } else if let selected {
                line
                HStack(spacing: 4) {
                    Button { open(selected.id) } label: { AtlasSouvenirRow(entry: selected) }
                        .accessibilityLabel([selected.title, selected.placeSummary].compactMap { $0 }.joined(separator: ", "))
                        .accessibilityHint("Opens this souvenir.").accessibilityIdentifier("map.selectedSouvenir")
                    control("Close preview", "xmark", "atlas.closePreview") { selectedID = nil }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
        }
        .foregroundStyle(GalleryTheme.ink).tint(GalleryTheme.accent).buttonStyle(.plain)
        .background { GalleryTheme.canvas.ignoresSafeArea() }
        .navigationTitle(world ? "" : (filterContext.tripID != nil ? "Trip map" : "Place map"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(world ? .hidden : .visible, for: .navigationBar)
        .toolbarBackground(GalleryTheme.canvas, for: .navigationBar)
        .onAppear { isVisible = true }
        .onDisappear { isVisible = false }
        .onChange(of: scope) { _, _ in
            selectedID = nil
            chooser = nil
            frame(world ? .globe : .scope)
        }
        .onChange(of: entries.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) { self.selectedID = nil }
        }
        .sheet(item: $chooser) { choice in
            NavigationStack {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Text(choice.title(in: groups))
                            .font(.system(.title, design: .serif, weight: .medium)).accessibilityAddTraits(.isHeader)
                            .padding(.vertical, 12)
                        ForEach(choice.entries(in: entries)) { entry in
                            line
                            Button {
                                selectedID = entry.id
                                if case .all = choice { frame(.souvenirs([entry.id])) }
                                chooser = nil
                            } label: { AtlasSouvenirRow(entry: entry) }
                            .accessibilityIdentifier("atlas.choice.\(entry.id.uuidString)")
                        }
                    }.padding(.horizontal, 20)
                }
                .foregroundStyle(GalleryTheme.ink).tint(GalleryTheme.accent).buttonStyle(.plain)
                .background { GalleryTheme.canvas.ignoresSafeArea() }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(GalleryTheme.canvas, for: .navigationBar)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { chooser = nil }.tint(GalleryTheme.accent) } }
            }
            .presentationDragIndicator(.visible).presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        }
    }

    private func savedPlaces(_ groups: [MapPinGroup]) -> some View {
        let sorted = groups.sorted { ($0.members.first?.placeSummary ?? "") < ($1.members.first?.placeSummary ?? "") }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Saved places")
                    .font(.system(.title3, design: .serif, weight: .medium))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, 12).padding(.bottom, 4)
                ForEach(sorted, id: \.location) { group in
                    if let item = group.members.first {
                        line
                        Button {
                            let ids = group.members.map(\.id)
                            if ids.count == 1 { frame(.souvenirs(Set(ids))) }
                            pick(ids, entries: group.members)
                        } label: {
                            HStack(spacing: 10) {
                                Text(item.placeSummary ?? item.title)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(group.members.count)").font(.subheadline.monospacedDigit())
                                    .foregroundStyle(GalleryTheme.secondary)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                    .foregroundStyle(GalleryTheme.accent)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(item.placeSummary ?? item.title), \(group.members.count) \(group.members.count == 1 ? "souvenir" : "souvenirs")")
                    }
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var heading: some View {
        Text(title).font(.system(.largeTitle, design: .serif, weight: .medium))
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }
    @ViewBuilder private var addButton: some View { if let onAdd { GalleryAddButton(title: "Add", action: onAdd) } }
    private var line: some View { Rectangle().fill(GalleryTheme.rule).frame(height: 0.5) }
    private func control(_ title: String, _ symbol: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).foregroundStyle(GalleryTheme.accent)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape([.interaction, .accessibility], Rectangle())
        }.accessibilityLabel(title).accessibilityIdentifier(id)
    }
    private func frame(_ target: AtlasFraming.Target) {
        framing = AtlasFraming(target: target, revision: framing.revision + 1)
    }
    private func pick(_ ids: [UUID], entries: [SouvenirMapAnnotation]) {
        if ids.count == 1 { selectedID = ids.first; return }
        let keys = Set(ids)
        let locations = Set(entries.filter { keys.contains($0.id) }.map(MapLocation.init))
        if !locations.isEmpty { chooser = .group(locations) }
    }
    private func open(_ id: UUID) {
        if let trip = filterContext.tripID { onOpenRoute(.tripSouvenir(tripID: trip, souvenirID: id)) }
        else { onOpenRoute(.souvenir(id)) }
    }
}

private enum AtlasChooser: Identifiable {
    case all
    case group(Set<MapLocation>)
    var id: String { switch self { case .all: "all"; case .group: "group" } }

    func entries(in entries: [SouvenirMapAnnotation]) -> [SouvenirMapAnnotation] {
        guard case .group(let locations) = self else { return entries }
        return entries.filter { locations.contains(MapLocation($0)) }
    }
    func title(in groups: [MapPinGroup]) -> String {
        if case .group(let locations) = self, locations.count == 1,
           let group = groups.first(where: { locations.contains($0.location) }),
           let place = group.members.first?.placeSummary { return place }
        return "Mapped souvenirs"
    }
}

private struct AtlasSouvenirRow: View {
    let entry: SouvenirMapAnnotation
    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let bytes = entry.thumbnailData, let image = UIImage(data: bytes) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    GalleryTheme.accent.overlay { Image(systemName: "mappin").foregroundStyle(GalleryTheme.onAccent) }
                }
            }
            .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 8)).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title).font(.headline)
                if let place = entry.placeSummary { Text(place).font(.subheadline).foregroundStyle(GalleryTheme.secondary) }
                if let trip = entry.tripTitle, trip != entry.placeSummary {
                    Text(trip).font(.caption).foregroundStyle(GalleryTheme.secondary)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(GalleryTheme.accent)
        }
        .multilineTextAlignment(.leading).padding(.vertical, 7).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }
}
private extension Souvenir {
    var mapRecord: MapSouvenirRecord? {
        guard let id else {
            return nil
        }

        return MapSouvenirRecord(
            souvenirID: id,
            title: title,
            acquiredDate: acquiredDate,
            updatedAt: updatedAt,
            tripID: trip?.id,
            tripTitle: trip?.title,
            tripDeletedAt: trip?.deletedAt,
            gotItInName: gotItInName,
            gotItInCity: gotItInCity,
            gotItInCountry: gotItInCountryCode,
            latitude: gotItInLatitude,
            longitude: gotItInLongitude,
            thumbnailData: mapPinThumbnailData
        )
    }
}

struct MapScreen_Previews: PreviewProvider {
    static var previews: some View {
        let environment = AppEnvironment.preview(.ready)
        return NavigationStack {
            MapScreen(
                filterContext: .library(storeScope: .privateLibrary),
                activeLibraryContext: .previewInviteSent,
                mapRepository: environment.dependencies.mapRepository,
                onOpenRoute: { _ in }
            )
        }
        .environmentObject(environment)
    }
}
