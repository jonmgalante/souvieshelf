import Foundation

struct ApprovedTripPhoto: Sendable {
    let id: UUID
    let displayURL: URL
    let thumbnailURL: URL
}

struct ApprovedTrip: Sendable {
    let id: UUID
    let useExisting: Bool
    let title: String
    let destination: String
    let start: Int
    let end: Int
    let photos: [ApprovedTripPhoto]
}

/// The measured change to one shelf trip, used both for the preview and the committed receipt.
struct DiscoveredTripChange: Equatable, Sendable {
    let title: String
    let createdTrip: Bool
    let addedPhotos: Int

    private var photos: String { addedPhotos == 1 ? "1 photo" : "\(addedPhotos) photos" }

    var action: String {
        if createdTrip { return "Add \(title) to Our Library" }
        if addedPhotos == 0 { return "Already in Our Library" }
        return "Add \(photos) to \(title)"
    }

    var receipt: String {
        if createdTrip {
            return addedPhotos == 0 ? "Added \(title) to Our Library." : "Added \(title) with \(photos) to Our Library."
        }
        if addedPhotos == 0 { return "\(title) is already in Our Library." }
        return "Added \(photos) to \(title)."
    }
}

struct ShelfTripMatch: Identifiable, Hashable {
    let id: UUID
    let title: String
    let destination: String
    let updatedAt: Date?
    let start: Int?
    let end: Int?

    init?(_ trip: Trip) {
        guard let id = trip.id, trip.deletedAt == nil else { return nil }
        self.id = id
        title = trip.title ?? "Untitled trip"
        updatedAt = trip.updatedAt
        destination = trip.destinationSummary ?? ""
        func day(_ civil: String?, _ fallback: Date?) -> Int? {
            if let date = CivilDay.date(civil, in: CivilDay.utc) { return TripDay.number(date, at: nil) }
            return fallback.map { TripDay.number($0, at: nil) }
        }
        start = day(trip.startCalendarDay, trip.startDate)
        end = day(trip.endCalendarDay, trip.endDate) ?? start
    }

    func matches(_ suggestion: TripSuggestion) -> Bool {
        guard let start, let end, start <= suggestion.end + 1, end >= suggestion.start - 1 else { return false }
        func normalized(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        }
        let existing = " " + normalized(title + " " + destination) + " "
        let names =
            suggestion.stops.flatMap { [$0.name, $0.country] }
            + suggestion.destination.components(separatedBy: ",") + [suggestion.title]
        return names.contains { name in
            let phrase = normalized(name)
            return !phrase.isEmpty && existing.contains(" " + phrase + " ")
        }
    }
}
