import Foundation
import Testing
@testable import SwiftXMP

// MARK: - Helpers

private let now = Date(timeIntervalSince1970: 1_700_000_000)
private let nowString = XMPDocument.dateString(now)

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "xmp", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func document(_ string: String) throws -> XMPDocument {
    try XMPDocument(data: Data(string.utf8))
}

private func string(_ data: Data) -> String {
    String(decoding: data, as: UTF8.self)
}

/// Serializes at the fixed `now`.
private func saved(_ document: XMPDocument) -> String {
    string(document.serialized(now: now))
}

private func setMetadataDate(_ xmp: String) -> String {
    xmp.replacingOccurrences(of: #"xmp:MetadataDate="[^"]*""#,
                             with: "xmp:MetadataDate=\"\(nowString)\"", options: .regularExpression)
}

private let fixtureNames = ["acr14_crop_look", "elements", "multi_description", "unicode_escaping"]
private let inlineFixtures = [Fixtures.cameraRaw, Fixtures.imagin, Fixtures.bare, Fixtures.attributeCreator]

// MARK: - Round trip

@Suite("XMPDocument round trip")
struct RoundTripTests {

    @Test(arguments: fixtureNames)
    func unchangedFileIsIdentical(_ name: String) throws {
        let data = try fixture(name)
        #expect(try XMPDocument(data: data).serialized() == data)
    }

    @Test(arguments: inlineFixtures)
    func unchangedInlineIsIdentical(_ xmp: String) throws {
        #expect(saved(try document(xmp)) == xmp)
    }

    @Test func changingAndRestoringIsIdentical() throws {
        let data = try fixture("acr14_crop_look")
        var doc = try XMPDocument(data: data)
        doc.metadata.rating = 5
        doc[.crs, "Exposure2012"] = .text("+1.00")
        doc.metadata.rating = 0
        doc[.crs, "Exposure2012"] = .text("+0.30")
        #expect(!doc.hasChanges)
        #expect(doc.serialized() == data)
    }

    @Test func keepsCRLF() throws {
        let xmp = Fixtures.cameraRaw.replacingOccurrences(of: "\n", with: "\r\n")
        var doc = try document(xmp)
        #expect(saved(doc) == xmp)
        doc.metadata.creator = nil
        doc.metadata.lens = nil
        doc[.dc, "subject"] = .bag([.text("a")])
        let out = saved(doc)
        #expect(!out.replacingOccurrences(of: "\r\n", with: "").contains("\n"))
        #expect(isWellFormedXML(out))
        #expect(try document(out)[.dc, "subject"] == .bag([.text("a")]))
    }

    @Test func keepsUTF8ByteOrderMark() throws {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data(Fixtures.imagin.utf8)
        var doc = try XMPDocument(data: data)
        #expect(doc.serialized() == data)
        doc.metadata.rating = 1
        let out = doc.serialized(now: now)
        #expect(out.starts(with: [0xEF, 0xBB, 0xBF]))
        #expect(try XMPDocument(data: out).metadata.rating == 1)
    }

    @Test(arguments: [true, false])
    func keepsUTF16(_ bigEndian: Bool) throws {
        let bom: [UInt8] = bigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE]
        let body = try #require(Fixtures.cameraRaw.data(using: bigEndian ? .utf16BigEndian : .utf16LittleEndian))
        for data in [Data(bom) + body, body] {
            var doc = try XMPDocument(data: data)
            #expect(doc.metadata.rights == "© 2024 Jane Doe")
            #expect(doc.serialized() == data)
            doc.metadata.label = "Ünïcode"
            let out = doc.serialized(now: now)
            #expect(out.starts(with: data.prefix(2)))
            #expect(try XMPDocument(data: out).metadata.label == "Ünïcode")
        }
    }
}

// MARK: - Reading

@Suite("XMPDocument reading")
struct ReadingTests {

    @Test func groupsPropertiesByNamespace() throws {
        let doc = try XMPDocument(data: try fixture("acr14_crop_look"))
        let crs = doc.properties(in: .crs)
        #expect(crs["Highlights2012"] == .text("-7"))
        #expect(crs["Exposure2012"] == .text("+0.30"))
        #expect(crs["AlreadyApplied"] == .text("False"))
        #expect(doc.properties(in: .crd)["CameraProfile"] == .text("Camera Neutral"))
        #expect(crs["CameraProfile"] == .text("Adobe Standard"))
        #expect(doc.properties(in: .exifEX)["LensModel"] == .text("FE 55mm F1.8 ZA"))
        #expect(doc.namespaces.isSuperset(of: [.xmp, .tiff, .exif, .exifEX, .aux, .dc, .photoshop, .xmpMM, .crd, .crs]))
    }

    @Test func keepsStructuresNested() throws {
        let doc = try XMPDocument(data: try fixture("acr14_crop_look"))
        let look = try #require(doc[.crs, "Look"])
        #expect(look[XMPName(.crs, "Name")] == .text("Kodak Ultramax 400 v2"))
        #expect(look[XMPName(.crs, "Group")] == .alt(["x-default": "RNI FILMS 5 Negative - Pro"]))
        let parameters = try #require(look[XMPName(.crs, "Parameters")])
        #expect(parameters[XMPName(.crs, "Highlights2012")] == .text("-20"))
        #expect(parameters[XMPName(.crs, "ToneCurvePV2012")] == .seq([.text("0, 0"), .text("255, 255")]))

        let preset = try #require(doc[.crs, "Preset"])
        #expect(preset[XMPName(.crs, "Parameters")] == .structure([
            XMPName(.crs, "Version"): .text("14.2"),
            XMPName(.crs, "ProcessVersion"): .text("11.0")
        ]))
        #expect(doc[.crs, "ToneCurvePV2012Red"] == .seq([.text("0, 0"), .text("255, 255")]))
    }

    @Test func readsStructuresAndArraysOfStructures() throws {
        let doc = try XMPDocument(data: try fixture("acr14_crop_look"))
        #expect(doc[.exif, "Flash"] == .structure([
            XMPName(.exif, "Fired"): .text("False"),
            XMPName(.exif, "Return"): .text("0"),
            XMPName(.exif, "Mode"): .text("2"),
            XMPName(.exif, "Function"): .text("False"),
            XMPName(.exif, "RedEyeMode"): .text("False")
        ]))
        let history = try #require(doc[.xmpMM, "History"]?.items)
        #expect(history.count == 2)
        #expect(history[1][XMPName(.stEvt, "softwareAgent")] == .text("Adobe Photoshop Camera Raw 14.2 (Macintosh)"))
    }

    @Test func readsMetadataFromAdobeSidecar() throws {
        let m = try XMPDocument(data: try fixture("acr14_crop_look")).metadata
        #expect(m == XmpMetadata(label: "Approved", rating: 0, creator: "Jane Doe", rights: "imagin",
                                 createDate: "2022-11-28T16:52:32+03:00", modifyDate: "2022-11-28T16:52:32+03:00",
                                 cameraModel: "ILCE-7M3", lens: "FE 55mm F1.8 ZA", focalLength: "550/10",
                                 aperture: "18/10", shutterSpeed: "1/250", iso: "500", exposureBias: "-10/10",
                                 hasEdits: true))
    }

    @Test func readsElementFormWithOtherPrefix() throws {
        let doc = try XMPDocument(data: try fixture("elements"))
        let m = doc.metadata
        #expect(m.rating == 4)
        #expect(m.label == "Green")
        #expect(m.createDate == "2021-05-01T09:30:00")
        #expect(m.cameraModel == "X-T4")
        #expect(m.iso == "160")
        #expect(m.rights == "© Jane Doe")
        #expect(m.hasEdits == false)
        #expect(doc[.dc, "subject"] == .bag([.text("street"), .text("night")]))
        #expect(doc[.dc, "rights"] == .alt(["x-default": "© Jane Doe", "en-US": "Jane Doe"]))
    }

    @Test func readsEveryDescription() throws {
        let m = try XMPDocument(data: try fixture("multi_description")).metadata
        #expect(m.cameraModel == "E-M1")
        #expect(m.rating == 2)
        #expect(m.lens == "M.12-40mm F2.8")
    }

    @Test func decodesEntitiesAndCDATA() throws {
        let doc = try XMPDocument(data: try fixture("unicode_escaping"))
        #expect(doc.metadata.label == #"Tom & "Jerry" <3"#)
        #expect(doc[.xmp, "Nickname"] == .text("single 'quoted'"))
        #expect(doc[.xmp, "CreatorTool"] == .text("Café 📷 🌅 ©"))
        #expect(doc[.dc, "title"] == .alt(["x-default": "Straße & 東京"]))
        #expect(doc[.dc, "description"] == .text("a <b>raw</b> note"))
    }
}

// MARK: - Saving

@Suite("XMPDocument saving")
struct SavingTests {

    @Test func changedAttributeChangesOnlyItsValue() throws {
        var doc = try document(Fixtures.imagin)
        doc.metadata.rating = 5
        let expected = setMetadataDate(Fixtures.imagin.replacingOccurrences(of: #"xmp:Rating="3""#, with: #"xmp:Rating="5""#))
        #expect(saved(doc) == expected)
    }

    @Test func changedElementChangesOnlyItsText() throws {
        let original = string(try fixture("elements"))
        var doc = try document(original)
        doc.metadata.rating = 1
        let expected = original
            .replacingOccurrences(of: "<xap:Rating>4</xap:Rating>", with: "<xap:Rating>1</xap:Rating>")
            .replacingOccurrences(of: #"xmlns:dc="http://purl.org/dc/elements/1.1/">"#,
                                  with: "xmlns:dc=\"http://purl.org/dc/elements/1.1/\"\n            xap:MetadataDate=\"\(nowString)\">")
        #expect(saved(doc) == expected)
    }

    @Test func removedAttributeTakesItsWhitespace() throws {
        var doc = try document(Fixtures.imagin)
        doc.metadata.label = nil
        let expected = setMetadataDate(Fixtures.imagin.replacingOccurrences(of: #"\n *xmp:Label="Green""#, with: "",
                                                                            options: .regularExpression))
        #expect(saved(doc) == expected)
    }

    @Test func removedElementTakesItsLines() throws {
        var doc = try document(Fixtures.cameraRaw)
        doc.metadata.rights = nil
        let expected = setMetadataDate(Fixtures.cameraRaw.replacingOccurrences(of: #"\n *<dc:rights>[\s\S]*?</dc:rights>"#,
                                                                               with: "", options: .regularExpression))
        #expect(saved(doc) == expected)
    }

    @Test func addedAttributeFollowsItsNamespace() throws {
        var doc = try document(Fixtures.bare)
        doc.metadata.rating = 2
        let expected = Fixtures.bare.replacingOccurrences(
            of: #"xmp:CreatorTool="Test""#,
            with: "xmp:CreatorTool=\"Test\"\n   xmp:Rating=\"2\"\n   xmp:MetadataDate=\"\(nowString)\"")
        #expect(saved(doc) == expected)
    }

    @Test func addedAttributeDeclaresItsNamespace() throws {
        var doc = try document(Fixtures.imagin)
        doc.metadata.cameraModel = "X100V"
        let out = saved(doc)
        #expect(out.contains("xmlns:dc=\"http://purl.org/dc/elements/1.1/\"\n    xmlns:tiff=\"http://ns.adobe.com/tiff/1.0/\"\n"))
        #expect(out.contains("xmp:Label=\"Green\"\n   tiff:Model=\"X100V\">"))
        #expect(isWellFormedXML(out))
        #expect(try document(out).metadata.cameraModel == "X100V")
    }

    @Test func addedArrayIsAnElementBeforeTheEnd() throws {
        var doc = try document(Fixtures.bare)
        doc.metadata.creator = "Jane"
        let expected = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about=""
                xmlns:xmp="http://ns.adobe.com/xap/1.0/"
                xmlns:dc="http://purl.org/dc/elements/1.1/"
               xmp:CreatorTool="Test"
               xmp:MetadataDate="\(nowString)">
               <dc:creator>
                <rdf:Seq>
                 <rdf:li>Jane</rdf:li>
                </rdf:Seq>
               </dc:creator>
              </rdf:Description>
             </rdf:RDF>
            </x:xmpmeta>
            """
        #expect(saved(doc) == expected)
    }

    @Test func selfClosingDescriptionIsOpened() throws {
        var doc = try document("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmp:Rating="1"/>
             </rdf:RDF>
            </x:xmpmeta>
            """)
        doc.metadata.rights = "CC0"
        let expected = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about="" xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmp:Rating="1" xmp:MetadataDate="\(nowString)">
               <dc:rights>
                <rdf:Alt>
                 <rdf:li xml:lang="x-default">CC0</rdf:li>
                </rdf:Alt>
               </dc:rights>
              </rdf:Description>
             </rdf:RDF>
            </x:xmpmeta>
            """
        #expect(saved(doc) == expected)
    }

    @Test func emptyRDFGetsADescription() throws {
        var doc = try document("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
             </rdf:RDF>
            </x:xmpmeta>
            """)
        doc.metadata.rating = 3
        doc.metadata.creator = "Jane"
        let out = saved(doc)
        #expect(isWellFormedXML(out))
        let m = try document(out).metadata
        #expect(m.rating == 3)
        #expect(m.creator == "Jane")
    }

    @Test func sameShapeListChangesOnlyLeafText() throws {
        var doc = try document(Fixtures.cameraRaw)
        doc.metadata.creator = "Ann"
        let expected = setMetadataDate(Fixtures.cameraRaw.replacingOccurrences(of: "<rdf:li>Jane Doe</rdf:li>",
                                                                               with: "<rdf:li>Ann</rdf:li>"))
        #expect(saved(doc) == expected)
    }

    @Test func otherShapeRewritesOnlyThatElement() throws {
        var doc = try document(Fixtures.cameraRaw)
        doc.metadata.creator = nil
        let expected = setMetadataDate(Fixtures.cameraRaw.replacingOccurrences(of: #"\n *<rdf:li>Jane Doe</rdf:li>"#,
                                                                               with: "", options: .regularExpression))
        #expect(saved(doc) == expected)
        #expect(try document(saved(doc)).metadata.creator == "John Roe")
    }

    @Test func nestedValuesArePatchedInPlace() throws {
        let original = string(try fixture("acr14_crop_look"))
        var doc = try document(original)
        var flash = try #require(doc[.exif, "Flash"])
        if case .structure(var fields) = flash {
            fields[XMPName(.exif, "Fired")] = .text("True")
            flash = .structure(fields)
        }
        doc[.exif, "Flash"] = flash
        let expected = setMetadataDate(original.replacingOccurrences(of: #"exif:Fired="False""#, with: #"exif:Fired="True""#))
        #expect(saved(doc) == expected)
    }

    @Test func newStructureFieldRewritesTheStructure() throws {
        var doc = try XMPDocument(data: try fixture("acr14_crop_look"))
        guard case .structure(var fields) = try #require(doc[.exif, "Flash"]) else { Issue.record(); return }
        fields[XMPName(.exif, "Extra")] = .text("1")
        doc[.exif, "Flash"] = .structure(fields)
        let out = saved(doc)
        #expect(isWellFormedXML(out))
        #expect(try document(out)[.exif, "Flash"] == .structure(fields))
        #expect(try document(out)[.crs, "Look"] == doc[.crs, "Look"])
    }

    @Test func explicitMetadataDateIsKept() throws {
        var doc = try document(Fixtures.imagin)
        doc.metadata.rating = 1
        doc[.xmp, "MetadataDate"] = .text("2001-01-01T00:00:00Z")
        #expect(try document(saved(doc))[.xmp, "MetadataDate"] == .text("2001-01-01T00:00:00Z"))
    }

    @Test func escapesValues() throws {
        var doc = try XMPDocument(data: try fixture("unicode_escaping"))
        doc.metadata.label = "A & B < C > \"D\""
        doc[.xmp, "Nickname"] = .text("it's")
        doc[.dc, "title"] = .alt(["x-default": "<b>&</b>"])
        doc[.xmp, "Note"] = .text("line 1\nline 2\ttab")
        let out = saved(doc)
        #expect(out.contains(#"xmp:Label="A &amp; B &lt; C &gt; &quot;D&quot;""#))
        #expect(out.contains("xmp:Nickname='it&apos;s'"))
        #expect(isWellFormedXML(out))
        let reread = try document(out)
        #expect(reread.metadata.label == "A & B < C > \"D\"")
        #expect(reread[.xmp, "Nickname"] == .text("it's"))
        #expect(reread[.dc, "title"] == .alt(["x-default": "<b>&</b>"]))
        #expect(reread[.xmp, "Note"] == .text("line 1\nline 2\ttab"))
        #expect(reread[.dc, "description"] == .text("a <b>raw</b> note"))
    }

    @Test func emptyDocumentIsValid() throws {
        let doc = XMPDocument.empty(now: now)
        let out = saved(doc)
        #expect(isWellFormedXML(out))
        #expect(out.hasSuffix("</x:xmpmeta>\n"))
        let m = doc.metadata
        #expect(m.rating == nil)
        #expect(m.label == nil)
        #expect(m.createDate == nowString)
        #expect(m.modifyDate == nowString)
        #expect(m.hasEdits == false)
    }
}

// MARK: - Metadata mapping

@Suite("XmpMetadata mapping")
struct MetadataMappingTests {

    private static let edited = XmpMetadata(
        label: "Blue", rating: 5, creator: "Ann", rights: "CC-BY", createDate: "2020-02-02T02:02:02Z",
        modifyDate: "2020-03-03T03:03:03Z", cameraModel: "Z 8", lens: "NIKKOR Z 50mm", focalLength: "50/1",
        aperture: "14/10", shutterSpeed: "1/1000", iso: "64", exposureBias: "+1/3", hasEdits: false)

    @Test(arguments: inlineFixtures + [Fixtures.sidecar("")])
    func everyFieldIsWritable(_ xmp: String) throws {
        var doc = try document(xmp)
        let hasEdits = doc.metadata.hasEdits
        doc.metadata = Self.edited
        let out = saved(doc)
        #expect(isWellFormedXML(out))
        let reread = try document(out).metadata
        #expect(reread.ignoringHasEdits == Self.edited.ignoringHasEdits)
        #expect(reread.hasEdits == hasEdits)
    }

    @Test(arguments: inlineFixtures)
    func everyFieldIsRemovable(_ xmp: String) throws {
        var doc = try document(xmp)
        doc.metadata = XmpMetadata(label: nil, rating: nil, creator: nil, rights: nil, createDate: nil,
                                   modifyDate: nil, cameraModel: nil, lens: nil, focalLength: nil,
                                   aperture: nil, shutterSpeed: nil, iso: nil, exposureBias: nil, hasEdits: false)
        let out = saved(doc)
        #expect(isWellFormedXML(out))
        let m = try document(out).metadata
        #expect([m.label, m.createDate, m.modifyDate, m.cameraModel, m.lens,
                 m.focalLength, m.aperture, m.shutterSpeed, m.iso, m.exposureBias].allSatisfy { $0 == nil })
        #expect(m.rating == nil)
        // Only the first creator is removed.
        #expect(m.creator == (xmp == Fixtures.cameraRaw ? "John Roe" : nil))
    }

    @Test func keepsOtherCreatorsAndLanguages() throws {
        var doc = try XMPDocument(data: try fixture("elements"))
        doc.metadata.rights = "© Ann"
        #expect(doc[.dc, "rights"] == .alt(["x-default": "© Ann", "en-US": "Jane Doe"]))

        var raw = try document(Fixtures.cameraRaw)
        raw.metadata.creator = "Ann"
        #expect(raw[.dc, "creator"] == .seq([.text("Ann"), .text("John Roe")]))
    }

    @Test func attributeFormStaysAttribute() throws {
        var doc = try document(Fixtures.attributeCreator)
        doc.metadata.creator = "Other"
        doc.metadata.rights = "None"
        let out = saved(doc)
        #expect(out.contains(#"dc:creator="Other""#))
        #expect(out.contains(#"dc:rights="None""#))
    }

    @Test func unchangedMetadataWritesNothing() throws {
        let data = try fixture("acr14_crop_look")
        var doc = try XMPDocument(data: data)
        doc.metadata = doc.metadata
        #expect(doc.serialized() == data)
    }
}

private extension XmpMetadata {
    var ignoringHasEdits: XmpMetadata {
        XmpMetadata(label: label, rating: rating, creator: creator, rights: rights, createDate: createDate,
                    modifyDate: modifyDate, cameraModel: cameraModel, lens: lens, focalLength: focalLength,
                    aperture: aperture, shutterSpeed: shutterSpeed, iso: iso, exposureBias: exposureBias,
                    hasEdits: false)
    }
}

// MARK: - Errors

@Suite("XMPDocument errors")
struct ErrorTests {

    @Test func rejectsDTD() {
        let xmp = #"<!DOCTYPE x [<!ENTITY a "b">]>"# + Fixtures.imagin
        #expect(throws: XMPError.dtdNotAllowed) { try document(xmp) }
    }

    @Test func rejectsNonXMP() {
        #expect(throws: XMPError.notXMP) { try document("<a><b/></a>") }
    }

    @Test func rejectsDeepNesting() {
        let xmp = String(repeating: "<a>", count: 300) + String(repeating: "</a>", count: 300)
        #expect(throws: XMPError.tooDeep) { try document(xmp) }
    }

    @Test func rejectsHugeInput() {
        #expect(throws: XMPError.tooLarge) { try XMPDocument(data: Data(count: XMLTree.maxSize + 1)) }
    }

    @Test(arguments: ["", "<x:xmpmeta", "<a></b>", "<a b=\"1></a>", "<a>&bogus;</a>", "text", "<a/><b/>"])
    func rejectsMalformed(_ xmp: String) {
        #expect(throws: (any Error).self) { try document(xmp) }
    }

    /// Truncated and corrupted input must throw or parse, never crash. Parsed input must still save.
    @Test func survivesCorruption() throws {
        let data = [UInt8](try fixture("acr14_crop_look"))
        var inputs: [[UInt8]] = stride(from: 0, to: data.count, by: 37).map { Array(data[..<$0]) }
        var seed: UInt64 = 42
        for _ in 0..<300 {
            var copy = data
            for _ in 0..<3 {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                copy[Int(seed >> 33) % copy.count] = UInt8(truncatingIfNeeded: seed >> 13)
            }
            inputs.append(copy)
        }
        for input in inputs {
            guard var doc = try? XMPDocument(data: Data(input)) else { continue }
            #expect(doc.serialized() == Data(input))
            doc.metadata.rating = 3
            doc.metadata.creator = "Ann"
            _ = doc.serialized()
        }
    }
}

// MARK: - Benchmark

@Suite("Benchmark", .enabled(if: ProcessInfo.processInfo.environment["SWIFTXMP_BENCH"] != nil))
struct BenchmarkTests {

    @Test func parseAndSave() throws {
        let data = try fixture("acr14_crop_look")
        let iterations = 2000
        let bytes = [UInt8](data)
        var clock = ContinuousClock.now
        for _ in 0..<iterations { _ = try XMLTree(bytes: bytes) }
        let tokenize = (ContinuousClock.now - clock) / iterations
        let tree = try XMLTree(bytes: bytes)
        clock = .now
        for _ in 0..<iterations { _ = try RDFReader.read(tree) }
        let rdf = (ContinuousClock.now - clock) / iterations
        clock = .now
        for _ in 0..<iterations { _ = try XMPDocument(data: data).metadata }
        let parse = (ContinuousClock.now - clock) / iterations
        clock = .now
        for _ in 0..<iterations {
            var doc = try XMPDocument(data: data)
            doc.metadata.rating = 4
            _ = doc.serialized()
        }
        let edit = (ContinuousClock.now - clock) / iterations
        print("SwiftXMP benchmark: tokenize \(tokenize), rdf \(rdf), parse+metadata \(parse), parse+edit+save \(edit) per file")
    }
}
