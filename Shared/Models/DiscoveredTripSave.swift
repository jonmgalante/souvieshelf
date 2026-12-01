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

struct ShelfTripMatch: Identifiable, Hashable {
    let id: UUID
    let title: String
    let destination: String
    let start: Int?
    let end: Int?

    init?(_ trip: Trip) {
        guard let id = trip.id, trip.deletedAt == nil else { return nil }
        self.id = id
        title = trip.title ?? "Untitled trip"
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
