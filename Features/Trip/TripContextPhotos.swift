import CoreData
import ImageIO
import SwiftUI

extension Trip {
    func galleryCoverThumbnail(souvenirCover: Data?) -> Data? {
        if let existing = coverThumbnailData ?? coverImageData ?? souvenirCover { return existing }
        let photos = contextPhotos as? Set<TripContextPhoto> ?? []
        let first = photos.sorted {
            ($0.createdAt ?? .distantPast, $0.id?.uuidString ?? "") < ($1.createdAt ?? .distantPast, $1.id?.uuidString ?? "")
        }.first { $0.thumbnailData != nil || $0.displayImageData != nil }
        return first?.thumbnailData ?? first?.displayImageData
    }
}

extension TripContextPhoto {
    func tripPhotoLabel(position: Int, total: Int) -> String {
        let ordinal = String(localized: "Trip photo \(position) of \(total)")
        guard let caption = Self.caption(in: displayImageData) ?? Self.caption(in: thumbnailData) else { return ordinal }
        return "\(ordinal), \(caption)"
    }

    // Image I/O maps embedded IPTC captions and TIFF descriptions to dc:description.
    private static func caption(in sharedData: Data?) -> String? {
        guard let sharedData,
              let source = CGImageSourceCreateWithData(sharedData as CFData, nil),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil),
              let description = CGImageMetadataCopyStringValueWithPath(metadata, nil, "dc:description" as CFString) as String?
        else { return nil }
        let caption = description.trimmingCharacters(in: .whitespacesAndNewlines)
        return caption.isEmpty ? nil : caption
    }
}

struct TripContextPhotos: View {
    let photos: FetchedResults<TripContextPhoto>
    let find: () -> Void
    @State private var opened: TripContextPhoto?
    @AccessibilityFocusState(for: .voiceOver) private var focusedPhoto: NSManagedObjectID?

    static func request(tripID: UUID, library: ActiveLibraryContext, persistence: PersistenceController) -> NSFetchRequest<TripContextPhoto> {
        let request = TripContextPhoto.fetchRequest()
        if let store = try? persistence.persistentStore(for: library.storeScope) {
            request.affectedStores = [store]
            request.predicate = NSPredicate(
                format: "trip.id == %@ AND trip.library.id == %@ AND trip.deletedAt == nil",
                tripID as CVarArg, library.libraryID as CVarArg)
        } else {
            request.predicate = NSPredicate(value: false)
        }
        request.sortDescriptors = [
            NSSortDescriptor(key: "createdAt", ascending: true), NSSortDescriptor(key: "id", ascending: true),
        ]
        return request
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Trip photos").font(.system(.title2, design: .serif)).accessibilityAddTraits(.isHeader)
            if photos.isEmpty {
                Text("No trip photos have been added.").font(.subheadline).foregroundStyle(
                    GalleryTheme.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 95))], spacing: 6) {
                    ForEach(Array(photos.enumerated()), id: \.element.objectID) { index, photo in
                        if let data = photo.thumbnailData ?? photo.displayImageData, let image = UIImage(data: data) {
                            Button {
                                opened = photo
                            } label: {
                                Rectangle().fill(GalleryTheme.surface).aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        Image(uiImage: image).resizable().scaledToFill().allowsHitTesting(false)
                                    }
                                    .clipped().cornerRadius(7).contentShape(Rectangle())
                            }
                            .accessibilityLabel(photo.tripPhotoLabel(position: index + 1, total: photos.count))
                            .accessibilityIdentifier("trip.contextPhoto")
                            .accessibilityFocused($focusedPhoto, equals: photo.objectID)
                        }
                    }
                }
            }
            Button("Find photos on this iPhone", systemImage: "photo.stack", action: find).frame(minHeight: 44)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .sheet(item: $opened) { photo in
                NavigationStack {
                    Group {
                        if let index = photos.firstIndex(where: { $0.objectID == photo.objectID }),
                           let data = photo.displayImageData ?? photo.thumbnailData, let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .accessibilityLabel(photo.tripPhotoLabel(position: index + 1, total: photos.count))
                        } else {
                            ContentUnavailableView("Trip photo unavailable", systemImage: "photo")
                        }
                    }
                    .navigationTitle("Trip photo").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { opened = nil } }
                }
                .onDisappear { focusedPhoto = photo.objectID }
            }
    }
}
