import CryptoKit
import Foundation
import Testing
@testable import SwiftXMP

private func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "xmp", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

private func string(_ data: Data) -> String {
    String(decoding: data, as: UTF8.self)
}

@Suite("Develop settings")
struct DevelopSettingsTests {

    @Test func readsCameraRawSidecar() throws {
        let develop = try XMPDocument(data: fixture("acr14_crop_look")).develop
        #expect(develop.processVersion == "11.0")
        #expect(develop.whiteBalance == "As Shot")
        #expect(develop.temperature == 4150)
        #expect(develop.tint == -2)
        #expect(develop.exposure == 0.3)
        #expect(develop.contrast == 0)
        #expect(develop.highlights == -7)
        #expect(develop.shadows == 65)
        #expect(develop.blacks == 16)
        #expect(develop.parametricShadowSplit == 25)
        #expect(develop.toneCurve == .linear)
        #expect(develop.toneCurveBlue == .linear)
    }

    @Test func readsLookWithoutMixingTopLevel() throws {
        let look = try #require(try XMPDocument(data: fixture("acr14_crop_look")).look)
        #expect(look.name == "Kodak Ultramax 400 v2")
        #expect(look.group == "RNI FILMS 5 Negative - Pro")
        #expect(look.amount == 1)
        #expect(look.rgbTableID == "6F5CFF06B1F1269F1E9627615D83D7DC")
        #expect(look.rgbTableAmount == 1)
        #expect(look.parameters.highlights == -20)
        #expect(look.parameters.exposure == nil)
        #expect(look.parameters.toneCurve == .linear)
        #expect(!look.unsupportedParameters.contains("ColorGradeBlending"))
        #expect(!look.unsupportedParameters.contains("ConvertToGrayscale"))
    }

    @Test func elementFormAndOtherValues() throws {
        let xmp = """
            <x:xmpmeta xmlns:x="adobe:ns:meta/">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about="" xmlns:c="http://ns.adobe.com/camera-raw-settings/1.0/">
               <c:Exposure2012>-1.25</c:Exposure2012>
               <c:Saturation>+12</c:Saturation>
               <c:Vibrance>abc</c:Vibrance>
               <c:ToneCurvePV2012><rdf:Seq><rdf:li>0, 10</rdf:li><rdf:li>255,251</rdf:li></rdf:Seq></c:ToneCurvePV2012>
              </rdf:Description>
             </rdf:RDF>
            </x:xmpmeta>
            """
        let develop = try XMPDocument(data: Data(xmp.utf8)).develop
        #expect(develop.exposure == -1.25)
        #expect(develop.saturation == 12)
        #expect(develop.vibrance == nil)
        #expect(develop.toneCurve == ToneCurve(points: [CurvePoint(0, 10), CurvePoint(255, 251)]))
    }

    @Test func formatsLikeCameraRaw() {
        #expect(DevelopSettings.formatExposure(0) == "0.00")
        #expect(DevelopSettings.formatExposure(-0.001) == "0.00")
        #expect(DevelopSettings.formatExposure(0.3) == "+0.30")
        #expect(DevelopSettings.formatExposure(-1.25) == "-1.25")
        #expect(DevelopSettings.formatExposure(5) == "+5.00")
        #expect(DevelopSettings.format(25, signed: true) == "+25")
        #expect(DevelopSettings.format(-7, signed: true) == "-7")
        #expect(DevelopSettings.format(0, signed: true) == "0")
        #expect(DevelopSettings.format(5350, signed: false) == "5350")
    }

    @Test func unchangedSettingsDontTouchTheFile() throws {
        let data = try fixture("acr14_crop_look")
        var document = try XMPDocument(data: data)
        var develop = document.develop
        develop.exposure = 0.30000000001
        document.develop = develop
        #expect(!document.hasChanges)
        #expect(document.serialized() == data)
    }

    @Test func changingOneSliderChangesOnlyThatValue() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let data = try fixture("acr14_crop_look")
        var document = try XMPDocument(data: data)
        document.develop.exposure = 1
        document.develop.whites = -15
        let saved = string(document.serialized(now: now))
        var expected = string(data)
            .replacingOccurrences(of: #"crs:Exposure2012="+0.30""#, with: #"crs:Exposure2012="+1.00""#)
        // Only the top-level value: the look's parameters also have crs:Whites2012="0".
        let whites = try #require(expected.range(of: #"crs:Whites2012="0""#))
        expected.replaceSubrange(whites, with: #"crs:Whites2012="-15""#)
        expected = expected.replacingOccurrences(of: #"xmp:MetadataDate="[^"]*""#,
                                                 with: "xmp:MetadataDate=\"\(XMPDocument.dateString(now))\"",
                                                 options: .regularExpression)
        #expect(saved == expected)
        let reread = try XMPDocument(data: Data(saved.utf8))
        #expect(reread.develop.exposure == 1)
        #expect(reread.look == document.look)
    }

    @Test func newSidecarGetsHasSettingsAndProcessVersion() throws {
        var document = XMPDocument.empty()
        var develop = DevelopSettings()
        develop.whiteBalance = "Custom"
        develop.temperature = 5600
        develop.tint = 10
        develop.exposure = -0.5
        develop.toneCurve = ToneCurve(points: [CurvePoint(0, 0), CurvePoint(128, 140), CurvePoint(255, 255)])
        document.develop = develop
        let reread = try XMPDocument(data: document.serialized())
        var expected = develop
        expected.processVersion = DevelopSettings.currentProcessVersion
        #expect(reread.develop == expected)
        #expect(reread[.crs, "HasSettings"] == .text("True"))
        #expect(reread[.crs, "Tint"] == .text("+10"))
        #expect(reread.unsupportedDevelopKeys.isEmpty)
    }

    @Test func removingAValueRemovesTheKey() throws {
        var document = try XMPDocument(data: fixture("acr14_crop_look"))
        document.develop.blacks = nil
        let reread = try XMPDocument(data: document.serialized())
        #expect(reread[.crs, "Blacks2012"] == nil)
        #expect(reread.develop.shadows == 65)
    }

    @Test func reportsUnsupportedKeys() {
        let fields: [String: XMPValue] = [
            "Exposure2012": .text("+1.00"),
            "Sharpness": .text("40"),
            "ConvertToGrayscale": .text("False"),
            "HueAdjustmentRed": .text("0"),
            "SaturationAdjustmentBlue": .text("-20"),
            "ColorGradeBlending": .text("50"),
            "CropRight": .text("1"),
            "CropTop": .text("0.1"),
            "Table_ABC": .text("..."),
            "ToneCurvePV2012": .seq([.text("0, 0"), .text("255, 255")])
        ]
        #expect(DevelopSettings.unsupportedKeys(in: fields) == ["CropTop", "SaturationAdjustmentBlue"])
    }
}

@Suite("ACR file")
struct ACRFileTests {

    /// Builds the layout Camera Raw writes, with 2 bytes of padding after each block.
    private func acr(_ tables: [RGBTable]) throws -> Data {
        let blocks = try tables.map { try Base85.decode($0.adobeEncoded()) }
        var out: [UInt8] = Array("ACR".utf8) + [0, 1, 0, 0, 0] + Array("ORF".utf8) + [0]
        func put(_ value: UInt64, _ size: Int) {
            out += (0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
        }
        put(UInt64(tables.count), 4)
        put(0, 4)
        var offset = 20 + 32 * tables.count
        for (table, block) in zip(tables, blocks) {
            out += Insecure.MD5.hash(data: table.record())
            put(UInt64(block.count), 8)
            put(UInt64(offset), 8)
            offset += block.count + 2
        }
        for block in blocks {
            out += block + [0, 0]
        }
        return Data(out)
    }

    @Test func readsTables() throws {
        let identity = try RGBTable.identity(divisions: 5)
        var samples = identity.samples
        samples[0] = 1234
        let other = try RGBTable(divisions: 5, samples: samples, primaries: .adobeRGB, gamma: .gamma2_2)
        let file = try ACRFile(data: acr([identity, other]))
        #expect(file.ids == [identity.fingerprint, other.fingerprint])
        #expect(try file.rgbTable(id: other.fingerprint) == other)
        #expect(try file.rgbTable(id: identity.fingerprint.lowercased()) == identity)
        #expect(try file.rgbTable(id: "missing") == nil)
    }

    @Test func rejectsBadInput() throws {
        let good = try acr([RGBTable.identity(divisions: 3)])
        var badMagic = good
        badMagic[0] = 0x42
        var tooMany = good
        tooMany[12] = 9
        var outOfRange = good
        outOfRange[44] = 0xFF
        for data in [Data(), badMagic, tooMany, outOfRange, good.prefix(30)] {
            #expect(throws: XMPError.self) {
                try ACRFile(data: data)
            }
        }
    }

    /// Real files written by Camera Raw, kept out of the repository (copyrighted looks).
    @Test func readsLocalSamples() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("xmps")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.pathExtension.lowercased() == "acr" {
            let file = try ACRFile(data: Data(contentsOf: url))
            #expect(!file.entries.isEmpty)
            if let id = file.ids.first, let table = try? file.rgbTable(id: id) {
                #expect(table.fingerprint == id)
            }
        }
    }
}
