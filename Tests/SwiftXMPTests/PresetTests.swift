import Foundation
import Testing
@testable import SwiftXMP

private let lookUUID = "5E7D9E5D47A040AB8CFB2D84C0F60028"
private let declaredTableID = "1111222233334444AAAABBBBCCCCDDDD"

private func lookPresetXMP(table: RGBTable) throws -> String {
    """
    <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
       crs:PresetType="Look"
       crs:Cluster="RNI"
       crs:UUID="\(lookUUID)"
       crs:SupportsAmount="True"
       crs:SupportsMonochrome="False"
       crs:CameraModelRestriction=""
       crs:Copyright="Really Nice Images (RNI)"
       crs:ContactInfo="http://reallyniceimages.com"
       crs:Version="14.2"
       crs:ProcessVersion="11.0"
       crs:Highlights2012="-20"
       crs:SplitToningShadowHue="210"
       crs:ToneCurveName2012="Linear"
       crs:HasSettings="True"
       crs:RGBTable="\(declaredTableID)"
       crs:Table_\(declaredTableID)="\(try table.adobeEncoded())">
       <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">Kodak Ultramax 400 v2</rdf:li></rdf:Alt></crs:Name>
       <crs:ShortName><rdf:Alt><rdf:li xml:lang="x-default">Ultramax</rdf:li></rdf:Alt></crs:ShortName>
       <crs:Group><rdf:Alt><rdf:li xml:lang="x-default">RNI FILMS 5 Negative - Pro</rdf:li></rdf:Alt></crs:Group>
       <crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 10</rdf:li><rdf:li>255, 255</rdf:li></rdf:Seq></crs:ToneCurvePV2012>
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>
    """
}

private let normalPresetXMP = """
    <x:xmpmeta xmlns:x="adobe:ns:meta/">
     <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
      <rdf:Description rdf:about=""
        xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
       crs:PresetType="Normal"
       crs:UUID="AAAABBBBCCCCDDDD0000111122223333"
       crs:SupportsAmount="False"
       crs:Version="14.2"
       crs:ProcessVersion="11.0"
       crs:GrainAmount="25"
       crs:Exposure2012="+0.30"
       crs:HasSettings="True">
       <crs:Name><rdf:Alt><rdf:li xml:lang="x-default">Ultramax Grain</rdf:li></rdf:Alt></crs:Name>
       <crs:Group><rdf:Alt><rdf:li xml:lang="x-default">RNI FILMS 5 Negative - Pro</rdf:li></rdf:Alt></crs:Group>
       <crs:Look>
        <rdf:Description crs:Name="Kodak Ultramax 400 v2" crs:Amount="0.500000"
          crs:UUID="\(lookUUID)" crs:Stubbed="true">
         <crs:Group><rdf:Alt><rdf:li xml:lang="x-default">RNI FILMS 5 Negative - Pro</rdf:li></rdf:Alt></crs:Group>
        </rdf:Description>
       </crs:Look>
      </rdf:Description>
     </rdf:RDF>
    </x:xmpmeta>
    """

@Suite("Presets")
struct PresetTests {
    let table: RGBTable
    let lookPreset: Preset

    init() throws {
        table = try RGBTable.identity(divisions: 3)
        lookPreset = try Preset(data: Data(lookPresetXMP(table: table).utf8))
    }

    @Test func parsesLookPreset() throws {
        #expect(lookPreset.kind == .look)
        #expect(lookPreset.name == "Kodak Ultramax 400 v2")
        #expect(lookPreset.group == "RNI FILMS 5 Negative - Pro")
        #expect(lookPreset.uuid == lookUUID)
        #expect(lookPreset.cluster == "RNI")
        #expect(lookPreset.rgbTableID == declaredTableID)
        #expect(try lookPreset.rgbTable() == table)
        #expect(lookPreset.settings["Highlights2012"] == .text("-20"))
        #expect(lookPreset.settings["Version"] == .text("14.2"))
        for key in ["PresetType", "Name", "ShortName", "Group", "UUID", "SupportsAmount", "RGBTable",
                    "HasSettings", "Table_\(declaredTableID)"] {
            #expect(lookPreset.settings[key] == nil, "\(key)")
        }
    }

    @Test func appliesLookLikeCameraRaw() throws {
        var document = XMPDocument.empty()
        try document.applyLook(lookPreset)
        let look = try #require(document.look)
        #expect(look.name == "Kodak Ultramax 400 v2")
        #expect(look.group == "RNI FILMS 5 Negative - Pro")
        #expect(look.uuid == lookUUID)
        #expect(look.amount == 1)
        #expect(look.parameters.highlights == -20)
        #expect(look.parameters.toneCurve == ToneCurve(points: [CurvePoint(0, 10), CurvePoint(255, 255)]))
        #expect(look.rgbTableID == table.fingerprint)
        #expect(try document.rgbTable(id: table.fingerprint) == table)
        // The look's settings stay inside the look.
        #expect(document[.crs, "Highlights2012"] == nil)
        #expect(document[.crs, "HasSettings"] == .text("True"))
        // Name as plain text, group as an alternative, like Camera Raw writes it.
        #expect(document[.crs, "Look"]?[XMPName(.crs, "Name")] == .text("Kodak Ultramax 400 v2"))
        #expect(document[.crs, "Look"]?[XMPName(.crs, "Group")] == .alt(["x-default": "RNI FILMS 5 Negative - Pro"]))
        #expect(document[.crs, "Look"]?[XMPName(.crs, "Parameters")]?[XMPName(.crs, "Version")] == .text("14.2"))

        let reread = try XMPDocument(data: document.serialized())
        #expect(reread.look == look)
        #expect(try reread.rgbTable(id: table.fingerprint) == table)
    }

    @Test func lookAmount() throws {
        var document = XMPDocument.empty()
        try document.applyLook(lookPreset, amount: 0.5)
        #expect(document.look?.amount == 0.5)
        document.setLookAmount(1.25)
        #expect(document[.crs, "Look"]?[XMPName(.crs, "Amount")] == .text("1.25"))
        #expect(Preset.formatAmount(1) == "1")
        #expect(Preset.formatAmount(0.333333333) == "0.333333")
    }

    @Test func removingLookRemovesItsTable() throws {
        var document = XMPDocument.empty()
        try document.applyLook(lookPreset)
        try document.applyLook(nil)
        #expect(document.look == nil)
        #expect(document.rgbTableIDs.isEmpty)
    }

    @Test func normalPresetResolvesStubbedLook() throws {
        let preset = try Preset(data: Data(normalPresetXMP.utf8))
        #expect(preset.kind == .normal)
        #expect(preset.name == "Ultramax Grain")
        let reference = try #require(preset.look)
        #expect(reference.isStubbed)
        #expect(reference.uuid == lookUUID)
        #expect(reference.amount == 0.5)

        var document = XMPDocument.empty()
        let missing = try document.apply(preset) { $0 == lookUUID ? lookPreset : nil }
        #expect(missing == nil)
        #expect(document[.crs, "GrainAmount"] == .text("25"))
        #expect(document.develop.exposure == 0.3)
        #expect(document[.crs, "Version"] == nil)
        #expect(document[.crs, "PresetType"] == nil)
        #expect(document.look?.name == "Kodak Ultramax 400 v2")
        #expect(document.look?.amount == 0.5)
        #expect(document.look?.parameters.highlights == -20)
    }

    @Test func unresolvedLookIsReported() throws {
        let preset = try Preset(data: Data(normalPresetXMP.utf8))
        var document = XMPDocument.empty()
        let missing = try document.apply(preset)
        #expect(missing?.uuid == lookUUID)
        #expect(document.look == nil)
        #expect(document[.crs, "GrainAmount"] == .text("25"))
    }

    @Test func equalNumbersAreNotRewritten() throws {
        let preset = try Preset(data: Data(normalPresetXMP.utf8).removingLook())
        var document = try XMPDocument(data: Data("""
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
             crs:ProcessVersion="11.0" crs:HasSettings="True" crs:Exposure2012="0.3" crs:GrainAmount="25.0"/>
            </rdf:RDF></x:xmpmeta>
            """.utf8))
        try document.apply(preset)
        #expect(!document.hasChanges)
    }

    @Test func sidecarIsNotAPreset() throws {
        let sidecar = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about="" xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
             crs:Exposure2012="0.3"/>
            </rdf:RDF></x:xmpmeta>
            """
        #expect(throws: XMPError.notPreset) { try Preset(data: Data(sidecar.utf8)) }
    }
}

private extension Data {
    /// The normal preset without its look.
    func removingLook() -> Data {
        var text = String(decoding: self, as: UTF8.self)
        if let start = text.range(of: "<crs:Look>"), let end = text.range(of: "</crs:Look>") {
            text.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return Data(text.utf8)
    }
}
