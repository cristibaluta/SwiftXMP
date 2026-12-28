import Foundation
import Testing
@testable import SwiftXMP

// `XmpParser.parseDate` only exists on macOS today. Remove the #if once it moves to shared code (X2).
#if os(macOS)
@Suite("Parse date")
struct ParseDateTests {

    private func utc(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }

    private func localComponents(_ date: Date) -> DateComponents {
        Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
    }

    @Test func isoWithOffset() {
        #expect(XmpParser.parseDate("2024-05-06T07:08:09+03:00") == utc("2024-05-06T04:08:09Z"))
    }

    @Test func isoWithZulu() {
        #expect(XmpParser.parseDate("2024-05-06T07:08:09Z") == utc("2024-05-06T07:08:09Z"))
    }

    @Test func isoWithFractionalSeconds() {
        #expect(XmpParser.parseDate("2024-05-06T07:08:09.250Z") == utc("2024-05-06T07:08:09.250Z"))
        #expect(XmpParser.parseDate("2024-09-06T10:15:30.12+03:00") == utc("2024-09-06T07:15:30.120Z"))
    }

    @Test func isoWithoutZoneIsLocalTime() throws {
        let date = try #require(XmpParser.parseDate("2024-05-06T07:08:09"))
        let c = localComponents(date)
        #expect([c.year, c.month, c.day, c.hour, c.minute, c.second] == [2024, 5, 6, 7, 8, 9])
    }

    @Test func exifFormatIsLocalTime() throws {
        let date = try #require(XmpParser.parseDate("2024:05:06 07:08:09"))
        let c = localComponents(date)
        #expect([c.year, c.month, c.day, c.hour, c.minute, c.second] == [2024, 5, 6, 7, 8, 9])
    }

    @Test(arguments: ["", "not a date", "2024-05-06", "06/05/2024 07:08:09"])
    func invalidReturnsNil(_ string: String) {
        #expect(XmpParser.parseDate(string) == nil)
    }

    @Test func parsesDatesWrittenByCreate() {
        let content = XmpParser.createXmpContent()
        let created = attributeValue("xmp:CreateDate", in: content) ?? ""
        let date = XmpParser.parseDate(created)
        #expect(date != nil)
        #expect(abs(date?.timeIntervalSinceNow ?? .infinity) < 120)
    }
}
#endif
