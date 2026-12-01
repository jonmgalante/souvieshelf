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
    var extendsDates = false

    func extendedDates(for trip: Trip?, after prior: ClosedRange<Int>? = nil) -> ClosedRange<Int>? {
        guard extendsDates, useExisting, let trip, let saved = ShelfTripMatch(trip), start <= end else { return nil }
        let previousStart = prior?.lowerBound ?? saved.start
        let previousEnd = prior?.upperBound ?? saved.end
        let range = min(start, previousStart ?? start)...max(end, previousEnd ?? end)
        return range.lowerBound == previousStart && range.upperBound == previousEnd ? nil : range
    }
}

/// The measured change to one shelf trip, used both for the preview and the committed receipt.
struct DiscoveredTripChange: Equatable, Sendable {
    let title: String
    let createdTrip: Bool
    let addedPhotos: Int
    var extendedDates: ClosedRange<Int>?

    private var photos: String { addedPhotos == 1 ? "1 photo" : "\(addedPhotos) photos" }

    var action: String {
        if createdTrip { return "Add \(title) to Our Library" }
        if extendedDates != nil { return addedPhotos == 0 ? "Extend \(title)" : "Extend \(title) and add \(photos)" }
        if addedPhotos == 0 { return "Already in Our Library" }
        return "Add \(photos) to \(title)"
    }

    var receipt: String {
        if createdTrip {
            return addedPhotos == 0 ? "Added \(title) to Our Library." : "Added \(title) with \(photos) to Our Library."
        }
        if let extendedDates {
            let dates = TripDay.range(extendedDates.lowerBound, extendedDates.upperBound)
            return addedPhotos == 0 ? "Extended \(title) to \(dates)." : "Extended \(title) to \(dates) and added \(photos)."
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

    func overlaps(_ suggestion: TripSuggestion) -> Bool {
        guard let start, let end else { return false }
        return start <= suggestion.end && end >= suggestion.start
    }

    func matches(_ suggestion: TripSuggestion) -> Bool {
        guard overlaps(suggestion) else { return false }
        func normalized(_ text: String) -> String {
            text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
                .lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        }
        let existing = " " + normalized(title + " " + destination) + " "
        let countries = Set(suggestion.stops.map { normalized($0.country) })
        return suggestion.stops.contains { stop in
            let phrase = normalized(stop.name)
            return !phrase.isEmpty && !countries.contains(phrase) && existing.contains(" " + phrase + " ")
        }
    }
}

enum DiscoveryTripTarget: Hashable {
    case choose, newTrip, existing(UUID)

    static func suggested(for item: TripSuggestion, among shelf: [ShelfTripMatch]) -> Self {
        if let id = item.extensionTripID { return .existing(id) }
        let overlapping = shelf.filter { $0.overlaps(item) }
        let specific = overlapping.filter { $0.matches(item) }
        if specific.count == 1 { return .existing(specific[0].id) }
        return overlapping.isEmpty ? .newTrip : .choose
    }
}
