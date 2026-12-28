import Foundation
import Testing
@testable import SwiftXMP

@Suite("Parse metadata")
struct ParseMetadataTests {

    @Test func readsEveryFieldFromCameraRawSidecar() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.cameraRaw))
        #expect(m.rating == 4)
        #expect(m.label == "Red")
        #expect(m.createDate == "2024-09-06T10:15:30.12+03:00")
        #expect(m.modifyDate == "2024-09-07T11:00:00+03:00")
        #expect(m.cameraModel == "E-M1MarkIII")
        #expect(m.lens == "OLYMPUS M.12-40mm F2.8")
        #expect(m.focalLength == "25/1")
        #expect(m.aperture == "28/10")
        #expect(m.shutterSpeed == "1/250")
        #expect(m.exposureBias == "-7/10")
        #expect(m.iso == "200")
        #expect(m.hasEdits)
    }

    @Test func creatorIsFirstItemOfSeq() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.cameraRaw))
        #expect(m.creator == "Jane Doe")
    }

    @Test func rightsIsDefaultItemOfAlt() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.cameraRaw))
        #expect(m.rights == "© 2024 Jane Doe")
    }

    @Test func creatorAndRightsFallBackToAttributes() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.attributeCreator))
        #expect(m.creator == "Studio")
        #expect(m.rights == "All rights reserved")
    }

    @Test func readsImaginSidecar() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.imagin))
        #expect(m.rating == 3)
        #expect(m.label == "Green")
        #expect(m.createDate == "2020-01-01T10:00:00+03:00")
        #expect(m.modifyDate == "2020-01-01T10:00:00+03:00")
        #expect(m.hasEdits == false)
    }

    @Test func absentFieldsAreNil() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.bare))
        #expect(m.label == nil)
        #expect(m.creator == nil)
        #expect(m.rights == nil)
        #expect(m.createDate == nil)
        #expect(m.modifyDate == nil)
        #expect(m.cameraModel == nil)
        #expect(m.lens == nil)
        #expect(m.focalLength == nil)
        #expect(m.aperture == nil)
        #expect(m.shutterSpeed == nil)
        #expect(m.iso == nil)
        #expect(m.exposureBias == nil)
        #expect(m.hasEdits == false)
    }

    @Test func emptyInputReturnsNil() {
        #expect(XmpParser.parseMetadata(from: "") == nil)
    }

    // Current behaviour the app relies on: no rating attribute means 0, not nil.
    @Test func missingRatingIsZero() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.bare))
        #expect(m.rating == 0)
    }

    @Test(arguments: [-1, 0, 1, 2, 3, 4, 5])
    func readsEveryRatingValue(_ rating: Int) throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.sidecar(#"xmp:Rating="\#(rating)""#)))
        #expect(m.rating == rating)
    }

    @Test func nonNumericRatingIsNil() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.sidecar(#"xmp:Rating="high""#)))
        #expect(m.rating == nil)
    }

    @Test func emptyLabelIsEmptyString() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.sidecar(#"xmp:Label="""#)))
        #expect(m.label == "")
    }

    @Test func attributesMayHaveSpacesAroundEquals() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.sidecar(#"xmp:Rating = "2" xmp:Label= "Blue""#)))
        #expect(m.rating == 2)
        #expect(m.label == "Blue")
    }

    @Test func cameraRawSettingsMarkFileAsEdited() throws {
        let plain = try #require(XmpParser.parseMetadata(from: Fixtures.sidecar(#"xmp:Rating="1""#)))
        #expect(plain.hasEdits == false)

        let edited = try #require(XmpParser.parseMetadata(from: Fixtures.sidecar(
            #"xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/" crs:Exposure2012="+1.00""#)))
        #expect(edited.hasEdits)
    }

    @Test func extractRatingMatchesParseMetadata() {
        #expect(XmpParser.extractRating(from: Fixtures.cameraRaw) == 4)
        #expect(XmpParser.extractRating(from: Fixtures.imagin) == 3)
        #expect(XmpParser.extractRating(from: Fixtures.bare) == 0)
    }

    @Test func extractLabelMatchesParseMetadata() {
        #expect(XmpParser.extractLabel(from: Fixtures.cameraRaw) == "Red")
        #expect(XmpParser.extractLabel(from: Fixtures.imagin) == "Green")
        #expect(XmpParser.extractLabel(from: Fixtures.bare) == nil)
    }
}
