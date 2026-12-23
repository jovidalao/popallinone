import XCTest
@testable import PopAllInOneCore

final class EntityDetectorTests: XCTestCase {
    private let china = Locale(identifier: "zh_CN"), us = Locale(identifier: "en_US")

    private func found(_ text: String, _ region: Locale? = nil) async -> String {
        guard let entity = await EntityDetector.detect(in: text, region: region ?? china) else { return "-" }
        return String(entity.actionID.dropFirst("special.".count))
    }

    func testChineseParcelNumbersNeedTheirPrefix() {
        XCTAssertEqual(EntityDetector.chineseParcel("顺丰快递 SF1234567890123，请查收")?.actionID, "special.track_parcel")
        XCTAssertNil(EntityDetector.chineseParcel("1234567890123"))
        XCTAssertNil(EntityDetector.chineseParcel("XSF12345678901234"))
    }

    /// Each line on the right was a wrong guess of the raw detector, or would only be noise in the capsule.
    func testOffersOnlyWhatCanBeActedOn() async throws {
        try XCTSkipUnless(EntityDetector.isAvailable, "DataDetection needs macOS 26")
        for (text, action) in [
            ("明天下午3点开会", "add_event"), ("下周三晚上八点", "add_event"), ("Lunch with Sam tomorrow at 1pm", "add_event"),
            ("2031年12月28日", "add_event"), ("会议时间：2031年12月28日（周日）15:00-16:30，地点：3号楼", "add_event"),
            ("上海市浦东新区世纪大道100号", "open_map"), ("1600 Amphitheatre Parkway, Mountain View, CA 94043", "open_map"),
            ("MU5137", "flight"), ("1Z999AA10123456784", "track_parcel"), ("I ran 5 miles", "convert_unit"), ("350°F for 20 minutes", "convert_unit"),
            ("我昨天买了三本书", "-"), ("今天天气真好", "-"), ("昨天下午3点开会", "-"), ("2019年3月5日", "-"), ("9:41", "-"), ("v2.10 at 3:45", "-"),
            ("周五", "-"), ("3 kg", "-"), ("RFC 2616", "-"), ("今天是个好日子，" + String(repeating: "我们去公园散步。", count: 40) + "明天下午3点开会", "-")
        ] {
            let result = await found(text)
            XCTAssertEqual(result, action, text)
        }
        let american = await found("180 cm", us), same = await found("5 miles", us)
        XCTAssertEqual(american, "convert_unit")
        XCTAssertEqual(same, "-")
    }

    func testADayAndATimeApartMakeOneEvent() async throws {
        try XCTSkipUnless(EntityDetector.isAvailable, "DataDetection needs macOS 26")
        guard case .event(_, let start, let end?, false) = await EntityDetector.detect(in: "会议时间：2031年12月28日（周日）15:00-16:30，地点：3号楼") else { return XCTFail() }
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: start)
        XCTAssertEqual([parts.year, parts.month, parts.day], [2031, 12, 28])
        XCTAssertEqual(end.timeIntervalSince(start), 5400)
        guard case .event(let title, _, _, _) = await EntityDetector.detect(in: "明天下午3点开会") else { return XCTFail() }
        XCTAssertEqual(title, "开会")
    }

    func testCalendarFileEscapesTheSelection() {
        let start = Date(timeIntervalSince1970: 1_924_700_400)
        let file = EntityDetector.iCalendar(title: "a, b; c", notes: "one\r\nEND:VEVENT\nBEGIN:VEVENT", start: start, end: nil, allDay: false)
        XCTAssertTrue(file.contains("SUMMARY:a\\, b\\; c\r\n"))
        XCTAssertEqual(file.components(separatedBy: "\r\nBEGIN:VEVENT").count, 2, "Selected text must not add an event of its own")
        XCTAssertTrue(file.contains("DTSTART:20301228T") && file.contains("DTEND:20301228T"))
    }

    func testExactFormatsWin() async {
        for text in ["https://example.com/2031-12-28", "2031-12-28T15:00:00Z", "{\"at\": \"tomorrow at 3pm\"}", "#FF0000"] {
            let analysis = await SmartContentDetector.analyzeFully(text: text, preferences: SmartDetectionPreferences())
            XCTAssertNil(analysis.entity, text)
        }
        var off = SmartDetectionPreferences()
        off.detectsEntities = false
        let analysis = await SmartContentDetector.analyzeFully(text: "SF1234567890123", preferences: off)
        XCTAssertNil(analysis.entity)
    }
}
