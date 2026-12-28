import Foundation
import Testing
@testable import SwiftXMP

@Suite("Update rating")
struct UpdateRatingTests {

    @Test(arguments: [0, 1, 2, 3, 4, 5])
    func replacesExistingRating(_ rating: Int) {
        let result = XmpParser.updateRating(in: Fixtures.cameraRaw, rating: rating)
        #expect(XmpParser.extractRating(from: result) == rating)
        #expect(attributeCount("xmp:Rating", in: result) == 1)
    }

    @Test func addsRatingWhenMissing() {
        let result = XmpParser.updateRating(in: Fixtures.bare, rating: 2)
        #expect(XmpParser.extractRating(from: result) == 2)
        #expect(attributeCount("xmp:Rating", in: result) == 1)
    }

    @Test func zeroIsWrittenNotRemoved() {
        let result = XmpParser.updateRating(in: Fixtures.imagin, rating: 0)
        #expect(attributeValue("xmp:Rating", in: result) == "0")
    }

    @Test func keepsOtherMetadata() throws {
        let before = try #require(XmpParser.parseMetadata(from: Fixtures.cameraRaw))
        let after = try #require(XmpParser.parseMetadata(from: XmpParser.updateRating(in: Fixtures.cameraRaw, rating: 1)))
        #expect(after.label == "Red")
        #expect(after.ignoringRatingAndLabel() == before.ignoringRatingAndLabel())
    }

    @Test func keepsDevelopSettings() {
        let result = XmpParser.updateRating(in: Fixtures.cameraRaw, rating: 1)
        #expect(attributeValue("crs:Exposure2012", in: result) == "+0.50")
        #expect(attributeValue("crs:Version", in: result) == "17.0")
    }

    @Test func updatesMetadataDate() {
        let result = XmpParser.updateRating(in: Fixtures.imagin, rating: 5)
        #expect(attributeCount("xmp:MetadataDate", in: result) == 1)
        #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: result)))
    }

    @Test func addsMetadataDateWhenMissing() {
        let result = XmpParser.updateRating(in: Fixtures.bare, rating: 5)
        #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: result)))
    }

    @Test func doesNotTouchCreateOrModifyDate() {
        let result = XmpParser.updateRating(in: Fixtures.imagin, rating: 5)
        #expect(attributeValue("xmp:CreateDate", in: result) == "2020-01-01T10:00:00+03:00")
        #expect(attributeValue("xmp:ModifyDate", in: result) == "2020-01-01T10:00:00+03:00")
    }

    @Test(arguments: [Fixtures.cameraRaw, Fixtures.imagin, Fixtures.bare, Fixtures.attributeCreator])
    func outputIsWellFormed(_ fixture: String) {
        #expect(isWellFormedXML(XmpParser.updateRating(in: fixture, rating: 3)))
    }
}

@Suite("Update label")
struct UpdateLabelTests {

    @Test(arguments: ["Red", "Yellow", "Green", "Blue", "Purple", "Select", "Second", "Approved", "Review", "To Do"])
    func replacesExistingLabel(_ label: String) {
        let result = XmpParser.updateLabel(in: Fixtures.cameraRaw, label: label)
        #expect(XmpParser.extractLabel(from: result) == label)
        #expect(attributeCount("xmp:Label", in: result) == 1)
    }

    @Test func addsLabelWhenMissing() {
        let result = XmpParser.updateLabel(in: Fixtures.bare, label: "Purple")
        #expect(XmpParser.extractLabel(from: result) == "Purple")
    }

    @Test(arguments: [nil, ""] as [String?])
    func nilOrEmptyRemovesLabel(_ label: String?) {
        let result = XmpParser.updateLabel(in: Fixtures.cameraRaw, label: label)
        #expect(XmpParser.extractLabel(from: result) == nil)
        #expect(attributeCount("xmp:Label", in: result) == 0)
    }

    @Test func keepsOtherMetadata() throws {
        let before = try #require(XmpParser.parseMetadata(from: Fixtures.cameraRaw))
        let after = try #require(XmpParser.parseMetadata(from: XmpParser.updateLabel(in: Fixtures.cameraRaw, label: "Blue")))
        #expect(after.rating == 4)
        #expect(after.ignoringRatingAndLabel() == before.ignoringRatingAndLabel())
    }

    @Test func updatesMetadataDate() {
        let result = XmpParser.updateLabel(in: Fixtures.imagin, label: "Blue")
        #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: result)))
    }

    @Test func removingLabelUpdatesMetadataDate() {
        let result = XmpParser.updateLabel(in: Fixtures.imagin, label: nil)
        #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: result)))
    }

    @Test(arguments: [Fixtures.cameraRaw, Fixtures.imagin, Fixtures.bare])
    func outputIsWellFormed(_ fixture: String) {
        #expect(isWellFormedXML(XmpParser.updateLabel(in: fixture, label: "Blue")))
        #expect(isWellFormedXML(XmpParser.updateLabel(in: fixture, label: nil)))
    }
}

@Suite("Replace label in place")
struct ReplaceLabelTests {

    @Test func replacesOnlyLabelAndMetadataDate() {
        let result = XmpParser.replaceLabel(in: Fixtures.cameraRaw, newLabel: "Blue")
        let expected = Fixtures.cameraRaw.replacingOccurrences(of: #"xmp:Label="Red""#, with: #"xmp:Label="Blue""#)
        #expect(normalizingMetadataDate(result) == normalizingMetadataDate(expected))
        #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: result)))
    }

    @Test func nilClearsExistingLabelToEmpty() {
        let result = XmpParser.replaceLabel(in: Fixtures.cameraRaw, newLabel: nil)
        #expect(XmpParser.extractLabel(from: result) == "")
        #expect(attributeCount("xmp:Label", in: result) == 1)
    }

    @Test func insertsLabelWhenMissing() throws {
        let result = XmpParser.replaceLabel(in: Fixtures.bare, newLabel: "Yellow")
        #expect(XmpParser.extractLabel(from: result) == "Yellow")
        #expect(attributeValue("xmp:CreatorTool", in: result) == "Test")
        #expect(isWellFormedXML(result))
    }

    @Test func nilDoesNotInsertLabel() {
        let result = XmpParser.replaceLabel(in: Fixtures.bare, newLabel: nil)
        #expect(attributeCount("xmp:Label", in: result) == 0)
    }

    @Test func insertsMetadataDateWhenMissing() {
        let result = XmpParser.replaceLabel(in: Fixtures.bare, newLabel: "Yellow")
        #expect(attributeCount("xmp:MetadataDate", in: result) == 1)
        #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: result)))
        #expect(isWellFormedXML(result))
    }

    @Test func keepsOtherMetadata() throws {
        let before = try #require(XmpParser.parseMetadata(from: Fixtures.cameraRaw))
        let after = try #require(XmpParser.parseMetadata(from: XmpParser.replaceLabel(in: Fixtures.cameraRaw, newLabel: "Blue")))
        #expect(after.label == "Blue")
        #expect(after.rating == 4)
        #expect(after.ignoringRatingAndLabel() == before.ignoringRatingAndLabel())
    }
}

@Suite("Create XMP")
struct CreateXmpTests {

    @Test func defaultsToRatingZeroAndNoLabel() throws {
        let content = XmpParser.createXmpContent()
        let m = try #require(XmpParser.parseMetadata(from: content))
        #expect(m.rating == 0)
        #expect(m.label == nil)
        #expect(attributeCount("xmp:Label", in: content) == 0)
    }

    @Test(arguments: [0, 1, 2, 3, 4, 5])
    func writesRating(_ rating: Int) {
        let content = XmpParser.createXmpContent(rating: rating)
        #expect(XmpParser.extractRating(from: content) == rating)
    }

    @Test func writesLabel() {
        let content = XmpParser.createXmpContent(rating: 2, label: "Green")
        #expect(XmpParser.extractRating(from: content) == 2)
        #expect(XmpParser.extractLabel(from: content) == "Green")
    }

    @Test func emptyLabelIsOmitted() {
        let content = XmpParser.createXmpContent(rating: 1, label: "")
        #expect(attributeCount("xmp:Label", in: content) == 0)
    }

    @Test func datesAreNow() {
        let content = XmpParser.createXmpContent(rating: 1)
        #expect(isRecentISODate(attributeValue("xmp:CreateDate", in: content)))
        #expect(isRecentISODate(attributeValue("xmp:ModifyDate", in: content)))
        #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: content)))
    }

    @Test func createDateMatchesParsedMetadata() throws {
        let content = XmpParser.createXmpContent(rating: 1)
        let m = try #require(XmpParser.parseMetadata(from: content))
        #expect(isRecentISODate(m.createDate))
        #expect(isRecentISODate(m.modifyDate))
    }

    @Test func eachAttributeAppearsOnce() {
        let content = XmpParser.createXmpContent(rating: 3, label: "Red")
        for name in ["xmp:Rating", "xmp:Label", "xmp:CreateDate", "xmp:ModifyDate", "xmp:MetadataDate"] {
            #expect(attributeCount(name, in: content) == 1, "\(name)")
        }
    }

    @Test func declaresXmpNamespace() {
        let content = XmpParser.createXmpContent()
        #expect(content.contains(#"xmlns:xmp="http://ns.adobe.com/xap/1.0/""#))
        #expect(content.contains(#"xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#""#))
    }

    @Test func isNotMarkedAsEdited() throws {
        let m = try #require(XmpParser.parseMetadata(from: XmpParser.createXmpContent(rating: 2, label: "Red")))
        #expect(m.hasEdits == false)
    }

    @Test func isWellFormed() {
        #expect(isWellFormedXML(XmpParser.createXmpContent()))
        #expect(isWellFormedXML(XmpParser.createXmpContent(rating: 5, label: "Purple")))
    }

    @Test func canBeEditedAfterCreation() {
        var content = XmpParser.createXmpContent(rating: 1, label: "Red")
        content = XmpParser.updateRating(in: content, rating: 4)
        content = XmpParser.updateLabel(in: content, label: "Blue")
        #expect(XmpParser.extractRating(from: content) == 4)
        #expect(XmpParser.extractLabel(from: content) == "Blue")
        #expect(isWellFormedXML(content))
    }
}
