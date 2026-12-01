import Foundation

/// A legacy SQL date is a Gregorian calendar day. Construct noon in the viewer's
/// time zone for native date pickers and use UTC noon in the sortable Date field.
enum CivilDay {
    static let utc = TimeZone(secondsFromGMT: 0)!

    static func date(_ text: String?, in zone: TimeZone) -> Date? {
        guard let text, text.utf8.count == 10 else { return nil }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let year = Int(parts[0]), year > 0,
              let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(year: year, month: month, day: day, hour: 12)
        guard let date = calendar.date(from: components), string(date, in: zone) == text else { return nil }
        return date
    }

    static func string(_ date: Date, in zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let values = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", values.year!, values.month!, values.day!)
    }
}

extension Souvenir {
    func acquisitionDate(in zone: TimeZone = .autoupdatingCurrent) -> Date? {
        CivilDay.date(acquiredCalendarDay, in: zone) ?? acquiredDate
    }

    func setAcquisitionDate(_ date: Date?, in zone: TimeZone = .autoupdatingCurrent) {
        guard legacyRecordID != nil else {
            acquiredDate = date
            return
        }
        acquiredCalendarDay = date.map { CivilDay.string($0, in: zone) }
        acquiredDate = CivilDay.date(acquiredCalendarDay, in: CivilDay.utc)
    }
}

extension Trip {
    var localStartDate: Date? { CivilDay.date(startCalendarDay, in: .autoupdatingCurrent) ?? startDate }
    var localEndDate: Date? { CivilDay.date(endCalendarDay, in: .autoupdatingCurrent) ?? endDate }

    func setTripDates(start: Date?, end: Date?, in zone: TimeZone = .autoupdatingCurrent) {
        guard legacyRecordID != nil || startCalendarDay != nil || endCalendarDay != nil else {
            startDate = start
            endDate = end
            return
        }
        startCalendarDay = start.map { CivilDay.string($0, in: zone) }
        endCalendarDay = end.map { CivilDay.string($0, in: zone) }
        startDate = CivilDay.date(startCalendarDay, in: CivilDay.utc)
        endDate = CivilDay.date(endCalendarDay, in: CivilDay.utc)
    }
}
