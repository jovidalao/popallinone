import Foundation
#if canImport(DataDetection)
import DataDetection
#endif

/// Something in the selected text that another app can act on.
public enum DetectedEntity: Equatable, Sendable {
    case event(title: String, start: Date, end: Date?, allDay: Bool)
    case address(String)
    case flight(String)
    case parcel(number: String, tracking: URL)
    /// Already converted to the units of the user's region.
    case measurement(String)

    var actionID: String {
        switch self {
        case .event: return "special.add_event"
        case .address: return "special.open_map"
        case .flight: return "special.flight"
        case .parcel: return "special.track_parcel"
        case .measurement: return "special.convert_unit"
        }
    }

    var title: String {
        switch self {
        case .event: return L("Add to Calendar", "添加到日历")
        case .address: return L("Show in Maps", "在地图中查看")
        case .flight(let code): return L("Flight \(code)", "查航班 \(code)")
        case .parcel: return L("Track Parcel", "查快递")
        case .measurement(let converted): return "= \(converted)"
        }
    }

    var icon: String {
        switch self {
        case .event: return "calendar"
        case .address: return "map"
        case .flight: return "airplane"
        case .parcel: return "shippingbox"
        case .measurement: return "ruler"
        }
    }

    var summaryTag: String {
        switch self {
        case .event: return L("Event", "日程")
        case .address: return L("Address", "地址")
        case .flight: return L("Flight", "航班")
        case .parcel: return L("Parcel", "快递")
        case .measurement(let converted): return L("Unit = \(converted)", "单位 = \(converted)")
        }
    }
}

/// Dates, addresses, flights, parcels and units, found on this Mac by Apple's DataDetection.
/// ponytail: macOS 26 and later only. NSDataDetector on older systems misses Chinese dates and addresses.
public enum EntityDetector {
    public static var isAvailable: Bool {
        #if canImport(DataDetection)
        if #available(macOS 26.0, *) { return true }
        #endif
        return false
    }

    /// Longer text is reading matter: a date or a distance somewhere in it is not why it was selected.
    static let maxLength = 300

    public static func detect(in text: String?, now: Date = Date(), region: Locale = .current) async -> DetectedEntity? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), text.count >= 2, text.count <= maxLength else { return nil }
        if let parcel = chineseParcel(text) { return parcel }
        #if canImport(DataDetection)
        if #available(macOS 26.0, *) { return await systemMatch(in: text, now: now, region: region) }
        #endif
        return nil
    }

    /// Carriers DataDetection does not know. Only numbers with the carrier's own prefix: bare digits could be anything.
    static func chineseParcel(_ text: String) -> DetectedEntity? {
        guard let range = text.range(of: #"(?<![A-Za-z0-9])(SF\d{13}|YT\d{13}|JT\d{13}|JD[VXK]?\d{12,13})(?![A-Za-z0-9])"#, options: .regularExpression) else { return nil }
        let number = String(text[range])
        let page = number.hasPrefix("SF") ? "https://www.sf-express.com/chn/sc/waybill/waybill-detail/" : "https://www.kuaidi100.com/chaxun?nu="
        return URL(string: page + number).map { .parcel(number: number, tracking: $0) }
    }

    /// An iCalendar file: opening it lets the user review the event in Calendar, and needs no calendar permission.
    static func iCalendar(title: String, notes: String, start: Date, end: Date?, allDay: Bool, now: Date = Date()) -> String {
        func escaped(_ s: String) -> String {
            s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;").replacingOccurrences(of: ",", with: "\\,")
                .replacingOccurrences(of: "\r\n", with: "\\n").replacingOccurrences(of: "\n", with: "\\n").replacingOccurrences(of: "\r", with: "\\n")
        }
        func stamp(_ date: Date, _ format: String, _ zone: TimeZone) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = zone
            f.dateFormat = format
            return f.string(from: date)
        }
        let utc = TimeZone(identifier: "UTC")!
        let when: [String]
        if allDay {
            let next = Calendar.current.date(byAdding: .day, value: 1, to: end ?? start) ?? start
            when = ["DTSTART;VALUE=DATE:\(stamp(start, "yyyyMMdd", .current))", "DTEND;VALUE=DATE:\(stamp(next, "yyyyMMdd", .current))"]
        } else {
            when = ["DTSTART:\(stamp(start, "yyyyMMdd'T'HHmmss'Z'", utc))", "DTEND:\(stamp(end ?? start.addingTimeInterval(3600), "yyyyMMdd'T'HHmmss'Z'", utc))"]
        }
        return (["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//PopAllInOne//EN", "BEGIN:VEVENT", "UID:\(UUID().uuidString)",
                 "DTSTAMP:\(stamp(now, "yyyyMMdd'T'HHmmss'Z'", utc))"] + when
            + ["SUMMARY:\(escaped(title))", "DESCRIPTION:\(escaped(notes))", "END:VEVENT", "END:VCALENDAR", ""]).joined(separator: "\r\n")
    }
}

#if canImport(DataDetection)
@available(macOS 26.0, *)
extension EntityDetector {
    private typealias Found = (range: Range<String.Index>, event: DataDetector.Match.SemanticDetails.CalendarEvent)

    private static func systemMatch(in text: String, now: Date, region: Locale) async -> DetectedEntity? {
        var events: [Found] = []
        var other: DetectedEntity?
        for await match in text.dataDetectorMatches([.calendarEvent, .postalAddress, .flightNumber, .shipmentTrackingNumber, .measurement]) {
            guard let range = match.range else { continue }
            switch match.details {
            case .calendarEvent(let event): events.append((range, event))
            case .postalAddress(let address): other = other ?? .address(address.fullAddress)
            case .flightNumber(let flight): other = other ?? .flight("\(flight.airlineCode)\(flight.flightNumber)")
            case .shipmentTrackingNumber(let parcel):
                if let url = parcel.trackingURL { other = other ?? .parcel(number: parcel.trackingNumber, tracking: url) }
            case .measurement(let measurement):
                if let dimension = measurement.possibleDimensions.first, let converted = convert(measurement.value, dimension, region: region) {
                    other = other ?? .measurement(converted)
                }
            default: break
            }
        }
        // An event first: its place is part of it.
        return event(from: events, in: text, now: now) ?? other
    }

    private static let clockOnly = #"^(?i)(at\s+|@\s*)?\d{1,2}[:：]\d{2}([:：]\d{2})?(\s*[-–—~至到]\s*\d{1,2}[:：]\d{2})?\s*([ap]\.?m\.?)?$"#

    /// "Yesterday I bought three books" also holds a date. Offered only for what can still be planned: a coming day with a
    /// clock time, or a selection that is nothing but a date.
    private static func event(from found: [Found], in text: String, now: Date) -> DetectedEntity? {
        let calendar = Calendar.current
        guard let timed = found.first(where: { !$0.event.allDay && $0.event.startDate != nil }) ?? found.first(where: { $0.event.startDate != nil }),
              var start = timed.event.startDate else { return nil }
        var end = timed.event.endDate
        let matched = text[timed.range]
        if timed.event.allDay {
            guard timed.range == text.startIndex..<text.endIndex, matched.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
        } else if let day = found.first(where: { $0.event.allDay })?.event.startDate, calendar.isDate(start, inSameDayAs: now) {
            // "28 December (Monday) 15:00-16:30" comes back as a day and, separately, a time today.
            let shift = calendar.startOfDay(for: day).timeIntervalSince(calendar.startOfDay(for: start))
            start += shift
            end = end.map { $0 + shift }
        } else if matched.range(of: clockOnly, options: .regularExpression) != nil {
            return nil // only a clock time: a video position, a log line, a score
        }
        guard start >= calendar.startOfDay(for: now) else { return nil }
        var title = found.count == 1 ? text.replacingCharacters(in: timed.range, with: " ") : text
        title = title.split(whereSeparator: \.isWhitespace).joined(separator: " ").trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        return .event(title: title.isEmpty ? L("New Event", "新建日程") : String(title.prefix(80)), start: start, end: end, allDay: timed.event.allDay)
    }

    private static let nonMetric: Set<String> = [
        "in", "ft", "yd", "mi", "lb", "oz", "st", "°F", "mph", "gal", "fl oz", "cup", "pt", "qt", "tsp", "tbsp", "in²", "ft²", "yd²", "mi²", "ac"
    ]

    /// nil when the text already uses the region's own system.
    private static func convert(_ value: Double, _ unit: Dimension, region: Locale) -> String? {
        guard nonMetric.contains(unit.symbol) != (region.measurementSystem == .us) else { return nil }
        let formatter = MeasurementFormatter()
        formatter.locale = Locale(identifier: "\(PopLocalization.isChinese ? "zh-Hans" : "en")_\(region.region?.identifier ?? "US")")
        formatter.unitOptions = .naturalScale
        formatter.numberFormatter.maximumFractionDigits = 2
        return formatter.string(from: Measurement(value: value, unit: unit))
    }
}
#endif
