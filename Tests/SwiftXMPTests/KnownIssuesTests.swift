import Foundation
import Testing
@testable import SwiftXMP

/// One test per problem in section 2 of SwiftXMP_Plan.md.
/// Each asserts the correct behaviour inside `withKnownIssue`, so it passes while the bug exists.
/// When the refactor fixes a bug, its test fails with "known issue was not recorded": remove the wrapper then.
@Suite("Known issues (plan §2)")
struct KnownIssuesTests {

    @Test func readsOnlyFirstDescription() throws {
        let xmp = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about="" xmlns:tiff="http://ns.adobe.com/tiff/1.0/" tiff:Model="E-M1"/>
              <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="3" xmp:Label="Red"/>
             </rdf:RDF>
            </x:xmpmeta>
            """
        let m = try #require(XmpParser.parseMetadata(from: xmp))
        #expect(m.cameraModel == "E-M1")
        withKnownIssue("Only the first rdf:Description is read") {
            #expect(m.rating == 3)
            #expect(m.label == "Red")
        }
    }

    @Test func ignoresElementForm() throws {
        let xmp = Fixtures.sidecar("", body: """

               <xmp:Rating>3</xmp:Rating>
               <xmp:Label>Red</xmp:Label>
            """)
        let m = try #require(XmpParser.parseMetadata(from: xmp))
        withKnownIssue("Rating and label are read from attributes only") {
            #expect(m.rating == 3)
            #expect(m.label == "Red")
        }
    }

    @Test func utf16LengthMismatchDropsAttributes() {
        // Characters outside the BMP are 1 Character but 2 UTF-16 units; ranges built with String.count fall short.
        // Text after the tag keeps the tag inside the (short) search range; the attribute scan is then truncated.
        let emoji = String(repeating: "📷", count: 80)
        let padding = String(repeating: "x", count: 300)
        let xmp = Fixtures.sidecar(#"xmp:Label="\#(emoji)" xmp:Rating="1""#,
                                   body: "\n   <xmp:Nickname>\(padding)</xmp:Nickname>")
        let result = XmpParser.updateRating(in: xmp, rating: 4)
        withKnownIssue("Regex ranges use String.count instead of UTF-16 length") {
            #expect(XmpParser.extractRating(from: result) == 4)
            #expect(XmpParser.extractLabel(from: result) == emoji)
            #expect(isRecentISODate(attributeValue("xmp:MetadataDate", in: result)))
        }
    }

    @Test func selfClosingDescriptionBreaksOnEdit() {
        let xmp = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="1"/>
             </rdf:RDF>
            </x:xmpmeta>
            """
        let result = XmpParser.replaceLabel(in: xmp, newLabel: "Red")
        withKnownIssue("Self-closing rdf:Description becomes invalid XML") {
            #expect(isWellFormedXML(result))
            #expect(XmpParser.extractLabel(from: result) == "Red")
        }
    }

    @Test func rewritesRdfAbout() {
        let xmp = Fixtures.imagin.replacingOccurrences(of: #"rdf:about="""#, with: #"rdf:about="uuid:1234""#)
        let result = XmpParser.updateRating(in: xmp, rating: 5)
        withKnownIssue("rdf:about is forced to empty") {
            #expect(attributeValue("rdf:about", in: result) == "uuid:1234")
        }
    }

    @Test func reordersUntouchedAttributes() throws {
        let result = XmpParser.updateRating(in: Fixtures.cameraRaw, rating: 1)
        let model = try #require(result.range(of: "tiff:Model="))
        let lens = try #require(result.range(of: "aux:Lens="))
        withKnownIssue("Attributes of rdf:Description are re-sorted") {
            #expect(model.lowerBound < lens.lowerBound)
        }
    }

    @Test func replaceLabelDoesNotEscape() {
        let result = XmpParser.replaceLabel(in: Fixtures.imagin, newLabel: #"Tom & "Jerry""#)
        withKnownIssue("Label is inserted without XML escaping") {
            #expect(isWellFormedXML(result))
        }
    }

    @Test func escapedLabelIsNotUnescapedOnRead() {
        let result = XmpParser.updateLabel(in: Fixtures.imagin, label: "R&D")
        #expect(isWellFormedXML(result))
        withKnownIssue("Attribute values are returned without XML unescaping") {
            #expect(XmpParser.extractLabel(from: result) == "R&D")
        }
    }

    @Test func defaultCameraRawSettingsCountAsEdits() throws {
        let xmp = Fixtures.sidecar(#"""
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
               crs:Version="17.0" crs:Exposure2012="+0.00" crs:Contrast2012="0" crs:WhiteBalance="As Shot"
            """#)
        let m = try #require(XmpParser.parseMetadata(from: xmp))
        withKnownIssue("hasEdits is contains(\"crs:\")") {
            #expect(m.hasEdits == false)
        }
    }

    // MARK: Decided behaviour changes (plan §8)

    @Test func missingRatingIsNil() throws {
        let m = try #require(XmpParser.parseMetadata(from: Fixtures.bare))
        withKnownIssue("Missing rating reads as 0; decided: nil") {
            #expect(m.rating == nil)
            #expect(XmpParser.extractRating(from: Fixtures.bare) == nil)
        }
    }
}
