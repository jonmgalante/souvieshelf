import Foundation

struct DiscoveryCoordinate: Codable, Hashable, Sendable {
    var latitude: Double
    var longitude: Double

    func distance(to other: Self) -> Double {
        let rad = Double.pi / 180
        let a =
            pow(sin((other.latitude - latitude) * rad / 2), 2)
            + cos(latitude * rad) * cos(other.latitude * rad)
            * pow(sin((other.longitude - longitude) * rad / 2), 2)
        return 12_742 * asin(sqrt(min(1, a)))
    }
}

struct DiscoveryAsset: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let date: Date?
    let point: DiscoveryCoordinate?
}

struct TripPlace: Codable, Hashable, Sendable {
    let name: String
    let country: String
    let point: DiscoveryCoordinate
    let timeZone: String?
    var label: String { [name, country].filter { !$0.isEmpty }.joined(separator: ", ") }
}

enum TripDay {
    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }

    // A civil day is stored as UTC midnight. Its visible label must use the same timezone.
    static func number(_ date: Date, at point: DiscoveryCoordinate?, zone: String? = nil) -> Int {
        let offset =
            zone.flatMap(TimeZone.init(identifier:))?.secondsFromGMT(for: date)
            ?? Int(((point?.longitude ?? 0) / 15).rounded()) * 3600
        return Int(floor((date.timeIntervalSince1970 + Double(offset)) / 86_400))
    }

    static func date(_ day: Int) -> Date { Date(timeIntervalSince1970: Double(day) * 86_400) }
    static func year(_ day: Int) -> Int { calendar.component(.year, from: date(day)) }
    static func label(_ day: Int) -> String {
        date(day).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: calendar.timeZone))
    }

    static func range(_ start: Int, _ end: Int) -> String {
        start == end ? label(start) : "\(label(start)) – \(label(end))"
    }
}

struct TripSuggestion: Identifiable, Codable, Equatable, Sendable {
    var id: String
    var title: String
    var destination: String
    var start: Int
    var end: Int
    var stops: [TripPlace]
    var count: Int
    var withoutLocation: Int
    var previews: [String]
    var sources: Set<String>
    var extensionTripID: UUID?
    var dateRange: String { TripDay.range(start, end) }

    func contains(_ asset: DiscoveryAsset) -> Bool {
        guard let date = asset.date else { return false }
        let nearest = asset.point.flatMap { point in
            stops.min { $0.point.distance(to: point) < $1.point.distance(to: point) }
        }
        let day = TripDay.number(date, at: asset.point, zone: nearest?.timeZone ?? stops.first?.timeZone)
        guard (start...end).contains(day) else { return false }
        guard let point = asset.point, let nearest else { return true }
        return nearest.point.distance(to: point) <= 95
    }
}

struct TripDayEvidence {
    var day: Int
    var place: TripPlace?
    var count = 0
    var first: Date
    var last: Date
    var firstID: String
    var lastID: String

    mutating func add(_ asset: DiscoveryAsset, date: Date) {
        if date < first {
            first = date
            firstID = asset.id
        }
        if date >= last {
            last = date
            lastID = asset.id
        }
        count += 1
    }
}

// Calendar-day summaries keep recognition proportional to active days and stops, not photographs.
struct TripEvidence {
    struct Key: Hashable {
        let day: Int
        let place: TripPlace?
    }
    private var days: [Key: TripDayEvidence] = [:]

    mutating func add(_ asset: DiscoveryAsset, place: TripPlace?) {
        guard let date = asset.date else { return }
        let day = TripDay.number(date, at: asset.point, zone: place?.timeZone)
        let key = Key(day: day, place: place)
        var entry =
            days[key]
            ?? TripDayEvidence(
                day: day, place: place, first: date, last: date,
                firstID: asset.id, lastID: asset.id)
        entry.add(asset, date: date)
        days[key] = entry
    }

    func suggestions() -> [TripSuggestion] {
        let calendar = Dictionary(grouping: days.values, by: \.day)
        let located = days.values.filter { $0.place != nil }
        // Home is local in time. Repeated weeks near a region establish a routine even
        // when the person moves. Brief repeated visits years apart don't establish one.
        var activity: [Region: Set<Int>] = [:]
        for entry in located {
            let region = Region(entry.place!.point)
            activity[region, default: []].insert(entry.day)
        }
        var nearby: [Region: (days: [Int], weeks: [Int])] = [:]
        for region in activity.keys {
            let dates = region.neighbours.reduce(into: Set<Int>()) { result, neighbour in
                if let days = activity[neighbour] { result.formUnion(days) }
            }.sorted()
            nearby[region] = (dates, Array(Set(dates.map { Int(floor(Double($0) / 7)) })).sorted())
        }
        func routine(_ entry: TripDayEvidence) -> Bool {
            guard let place = entry.place, let region = nearby[Region(place.point)] else { return false }
            let lo = region.days.partitionPoint(entry.day - 65)
            let hi = region.days.partitionPoint(entry.day + 66)
            guard hi - lo >= 4, region.days[hi - 1] - region.days[lo] >= 24 else { return false }
            let firstWeek = Int(floor(Double(region.days[lo]) / 7))
            let lastWeek = Int(floor(Double(region.days[hi - 1]) / 7))
            return region.weeks.partitionPoint(lastWeek + 1) - region.weeks.partitionPoint(firstWeek) >= 4
        }

        var groups: [[TripDayEvidence]] = []
        var current: [TripDayEvidence] = []
        func finish() {
            if !current.isEmpty {
                groups.append(current)
                current.removeAll(keepingCapacity: true)
            }
        }
        for day in calendar.keys.sorted() {
            let entries = calendar[day]!.sorted {
                $0.first == $1.first ? $0.firstID < $1.firstID : $0.first < $1.first
            }
            let away = entries.filter { $0.place != nil && !routine($0) }
            if away.isEmpty {
                if entries.contains(where: { $0.place != nil }) { finish() }
                continue
            }
            for stop in away {
                if let previous = current.last {
                    let gap = day - previous.day
                    let distance = previous.place!.point.distance(to: stop.place!.point)
                    if gap > 6 || distance > 850 || (gap > 2 && distance > 250) { finish() }
                }
                current.append(stop)
            }
        }
        finish()
        return groups.compactMap { group in
            guard let first = group.first, let last = group.last else { return nil }
            let count = group.reduce(0) { $0 + $1.count }
            let duration = last.last.timeIntervalSince(first.first)
            // A lone airport stop, or a burst of photos at a single instant, remains unassigned.
            guard (first.day < last.day && count >= 2) || (count >= 3 && duration >= 3 * 3600) else {
                return nil
            }
            var stops: [TripPlace] = []
            var seen = Set<TripPlace>()
            for e in group where seen.insert(e.place!).inserted { stops.append(e.place!) }
            let unlocated = (first.day...last.day).compactMap {
                calendar[$0]?.first(where: { $0.place == nil })
            }
            let contextCount = unlocated.reduce(0) { $0 + $1.count }
            let evidence = (group + unlocated).sorted { $0.first < $1.first }
            var thumbnails: [String] = []
            for idx in [0, (evidence.count - 1) / 2, evidence.count - 1] {
                for id in [evidence[idx].firstID, evidence[idx].lastID] where !thumbnails.contains(id) {
                    thumbnails.append(id)
                }
            }
            let title = stops.prefix(3).map(\.name).joined(separator: " & ")
            let countries = stops.map(\.country).reduce(into: [String]()) {
                if !$0.contains($1) && !$1.isEmpty { $0.append($1) }
            }
            let key = "\(first.day)/\(first.place!.point.latitude)/\(first.place!.point.longitude)"
            return TripSuggestion(
                id: key, title: title, destination: (stops.map(\.name) + countries).joined(separator: ", "),
                start: first.day, end: last.day, stops: stops, count: count + contextCount,
                withoutLocation: contextCount, previews: Array(thumbnails.prefix(3)), sources: [key])
        }.sorted { $0.start > $1.start }
    }

    private struct Region: Hashable {
        let lat: Int, lon: Int
        init(_ point: DiscoveryCoordinate) {
            lat = Int(floor(point.latitude * 2))
            lon = Int(floor(point.longitude * 2))
        }
        init(lat: Int, lon: Int) {
            self.lat = lat
            self.lon = ((lon + 360) % 720 + 720) % 720 - 360
        }
        var neighbours: [Self] {
            (-1...1).flatMap { dy in (-1...1).map { dx in Self(lat: lat + dy, lon: lon + dx) } }
        }
    }
}

extension Array where Element == Int {
    fileprivate func partitionPoint(_ lower: Int) -> Int {
        var low = 0
        var high = count
        while low < high {
            let mid = (low + high) / 2
            if self[mid] < lower { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
