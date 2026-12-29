import Foundation
import Testing
@testable import SwiftXMP

/// Asymmetric 3×3×3 table: red passes through, green is constant, blue is inverted.
private func asymmetricTable() throws -> RGBTable {
    let identity: [UInt16] = [0, 32768, 65535]
    var samples: [UInt16] = []
    for r in 0..<3 {
        for _ in 0..<3 {
            for b in 0..<3 {
                samples += [identity[r], 0x1234, 0xFFFF - identity[b]]
            }
        }
    }
    return try RGBTable(divisions: 3, samples: samples)
}

/// Computed independently in Python (struct + zlib.compress + the base85 alphabet) from the same table.
private let asymmetricEncoded = "A2000OcImwBRLy12n?*w?zLv}UHy'FK7jHFb@AObP6A{Gk|V]!j!ob7G=w=OwL^2"
private let asymmetricID = "2DF7C26462872EF2AC6B40D36821A705"

/// Deterministic pseudo-random table.
private func noisyTable(divisions: Int) throws -> RGBTable {
    var state: UInt32 = 12345
    let samples = (0..<(divisions * divisions * divisions * 3)).map { _ -> UInt16 in
        state = state &* 1_664_525 &+ 1_013_904_223
        return UInt16(truncatingIfNeeded: state >> 16)
    }
    return try RGBTable(divisions: divisions, samples: samples, primaries: .proPhoto, gamma: .linear,
                        gamut: .extend, minAmount: 0, maxAmount: 1.5)
}

private func lines(_ data: Data) -> [String] {
    String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
}

@Suite("Tables")
struct TableTests {
    @Test func base85RoundTripsEveryChunkLength() throws {
        #expect(Base85.encode([]) == "")
        for count in 0...9 {
            let bytes = (0..<count).map { UInt8(truncatingIfNeeded: $0 * 37 + 200) }
            let encoded = Base85.encode(bytes)
            #expect(encoded.count == count / 4 * 5 + (count % 4 == 0 ? 0 : count % 4 + 1))
            #expect(try Base85.decode(encoded) == bytes)
        }
    }

    @Test func matchesReferenceEncoding() throws {
        let table = try asymmetricTable()
        #expect(try table.adobeEncoded() == asymmetricEncoded)
        #expect(table.fingerprint == asymmetricID)
        #expect(try RGBTable(adobeEncoded: asymmetricEncoded) == table)
    }

    @Test func identityStoresZeroDifferences() throws {
        let table = try RGBTable.identity(divisions: 32)
        let record = table.record()
        #expect(record[16..<(16 + 32 * 32 * 32 * 6)].allSatisfy { $0 == 0 })
        #expect(table[0, 0, 0] == (0, 0, 0))
        #expect(table[31, 0, 31] == (0xFFFF, 0, 0xFFFF))
        #expect(table[16, 8, 1] == RGBTable.identityValues(32).withUnsafeBufferPointer { ($0[16], $0[8], $0[1]) })
        #expect(try RGBTable(adobeEncoded: table.adobeEncoded()) == table)
    }

    @Test(arguments: [3, 17, 32])
    func decodeEncodeDecode(divisions: Int) throws {
        let table = try noisyTable(divisions: divisions)
        let decoded = try RGBTable(adobeEncoded: table.adobeEncoded())
        #expect(decoded == table)
        #expect(decoded.fingerprint == table.fingerprint)
        #expect(try decoded.adobeEncoded() == table.adobeEncoded())
    }

    @Test func corruptInputThrows() throws {
        var flipped = Array(asymmetricEncoded)
        flipped[20] = flipped[20] == "a" ? "b" : "a"
        let wrongSize = Base85.encode([0x10, 0, 0, 0] + Array(try Base85.decode(asymmetricEncoded).dropFirst(4)))
        let bad = [
            "",
            "0",
            "~~~~~",                                // outside the alphabet
            "#####",                                // overflows 32 bits
            String(asymmetricEncoded.dropLast(10)), // truncated stream
            String(flipped),                        // altered stream
            wrongSize,                              // size prefix doesn't match
            Base85.encode([0xFF, 0xFF, 0xFF, 0x7F]) // absurd size, no data
        ]
        for input in bad {
            #expect(throws: XMPError.self, "\(input)") {
                try RGBTable(adobeEncoded: input)
            }
        }
        #expect(throws: XMPError.self) {
            try RGBTable(divisions: 2, samples: Array(repeating: 0, count: 24))
        }
        #expect(throws: XMPError.self) {
            try RGBTable(divisions: 3, samples: [0])
        }
    }

    @Test func unsupportedRecordsThrow() throws {
        var record = try asymmetricTable().record()
        record[8] = 1 // 1D
        #expect(throws: XMPError.invalidTable(reason: "1D tables are not supported")) {
            try RGBTable(record: record)
        }
        record = try asymmetricTable().record()
        record.append(0)
        #expect(throws: XMPError.invalidTable(reason: "unexpected trailing data")) {
            try RGBTable(record: record)
        }
    }

    @Test func recordWithoutTrailingFieldsUsesDefaults() throws {
        let record = try noisyTable(divisions: 3).record().dropLast(28)
        let table = try RGBTable(record: Array(record))
        #expect(table.primaries == .sRGB)
        #expect(table.gamma == .sRGB)
        #expect(table.gamut == .clip)
        #expect(table.minAmount == 0)
        #expect(table.maxAmount == 2)
    }

    // MARK: - .cube

    @Test func cubeVariesRedFastest() throws {
        let cube = lines(try RGBTable.identity(divisions: 3).cubeData(title: "Test \"x\""))
        #expect(Array(cube.prefix(4)) == ["TITLE \"Test x\"", "LUT_3D_SIZE 3", "DOMAIN_MIN 0.0 0.0 0.0", "DOMAIN_MAX 1.0 1.0 1.0"])
        #expect(cube.count == 4 + 27)
        // Line index is r + 3g + 9b; 32768 / 65535 = 0.500008.
        #expect(cube[4] == "0.000000 0.000000 0.000000")
        #expect(cube[4 + 1] == "0.500008 0.000000 0.000000")
        #expect(cube[4 + 2] == "1.000000 0.000000 0.000000")
        #expect(cube[4 + 3] == "0.000000 0.500008 0.000000")
        #expect(cube[4 + 9] == "0.000000 0.000000 0.500008")
        #expect(cube[4 + 26] == "1.000000 1.000000 1.000000")
        let asymmetric = lines(try asymmetricTable().cubeData()) // no TITLE: data starts at line 3
        // Red passes, green is constant 0x1234 = 0.071107, blue is inverted.
        #expect(asymmetric[3] == "0.000000 0.071107 1.000000")
        #expect(asymmetric[3 + 2] == "1.000000 0.071107 1.000000")
        #expect(asymmetric[3 + 18] == "0.000000 0.071107 0.000000")
    }

    @Test func cubeToTableToCube() throws {
        let table = try noisyTable(divisions: 17)
        let cube = table.cubeData()
        let back = try RGBTable(cube: cube, primaries: .proPhoto, gamma: .linear, gamut: .extend)
        #expect(back.samples == table.samples)
        #expect(back.cubeData() == cube)
    }

    @Test func cubeFromFloats() throws {
        let text = """
        # comment
        TITLE "Floats"
        LUT_3D_SIZE 3

        0.5 0.25 0.125
        1.2 -0.1 0.333333
        """ + String(repeating: "\n0 0 0", count: 24) + "\n1e0 1 1\n"
        let table = try RGBTable(cube: Data(text.utf8), primaries: .sRGB, gamma: .sRGB)
        #expect(table[0, 0, 0] == (32768, 16384, 8192))
        #expect(table[1, 0, 0] == (65535, 0, 21845)) // clipped, rounded
        #expect(table[2, 2, 2] == (65535, 65535, 65535))
    }

    @Test func invalidCubesThrow() {
        let bad = [
            "0 0 0",
            "LUT_1D_SIZE 2\n0 0 0\n1 1 1",
            "LUT_3D_SIZE 3\n" + String(repeating: "0 0 0\n", count: 26),
            "LUT_3D_SIZE 3\n" + String(repeating: "0 0 0\n", count: 28),
            "LUT_3D_SIZE 3\nDOMAIN_MAX 2 2 2\n" + String(repeating: "0 0 0\n", count: 27),
            "LUT_3D_SIZE 3\n" + String(repeating: "0 0 nan\n", count: 27),
            "LUT_3D_SIZE 2\n" + String(repeating: "0 0 0\n", count: 8), // below the minimum size
            "LUT_3D_SIZE 1000\n0 0 0"
        ]
        for text in bad {
            #expect(throws: XMPError.self, "\(text.prefix(30))") {
                try RGBTable(cube: Data(text.utf8), primaries: .sRGB, gamma: .sRGB)
            }
        }
    }

    // MARK: - Document

    @Test func addedTableReadsBack() throws {
        var document = XMPDocument.empty()
        let table = try noisyTable(divisions: 4)
        let id = try document.addRGBTable(table)
        #expect(id == table.fingerprint)
        let reread = try XMPDocument(data: document.serialized())
        #expect(reread.rgbTableIDs == [id])
        #expect(try reread.rgbTable(id: id) == table)
        #expect(try reread.rgbTable(id: "missing") == nil)
    }
}

// MARK: - Local Camera Raw sample

/// A sidecar with a commercial look (copyright Really Nice Images) and personal data.
/// Kept out of git (`xmps/` is ignored); these tests run only when it is present.
private let localSample = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .appendingPathComponent("xmps/DSC09536.xmp")
private let hasLocalSample = FileManager.default.fileExists(atPath: localSample.path)

@Suite("Tables, local Camera Raw sample", .enabled(if: hasLocalSample))
struct LocalTableTests {
    private let declaredID = "6F5CFF06B1F1269F1E9627615D83D7DC"

    @Test func decodesTheEmbeddedLook() throws {
        let document = try XMPDocument(data: Data(contentsOf: localSample))
        #expect(document.rgbTableIDs == [declaredID])
        let table = try #require(try document.rgbTable(id: declaredID))
        #expect(table.fingerprint == declaredID)
        #expect(table.divisions == 32)
        #expect(table.primaries == .sRGB)
        #expect(table.gamma == .sRGB)
        #expect(table.gamut == .clip)
        #expect(table.minAmount == 0)
        #expect(table.maxAmount == 2)

        guard case .structure(let look)? = document[.crs, "Look"],
              case .structure(let parameters)? = look[XMPName(.crs, "Parameters")] else {
            Issue.record("no look parameters")
            return
        }
        #expect(parameters[XMPName(.crs, "RGBTable")]?.text == declaredID)
    }

    @Test func reencodesByteForByte() throws {
        let document = try XMPDocument(data: Data(contentsOf: localSample))
        let original = try #require(document[.crs, "Table_\(declaredID)"]?.text)
        let table = try RGBTable(adobeEncoded: original)
        #expect(try table.adobeEncoded() == original)
    }

    @Test func documentRoundTrips() throws {
        let data = try Data(contentsOf: localSample)
        var document = try XMPDocument(data: data)
        #expect(document.serialized() == data)
        document.metadata.rating = 3
        let edited = try XMPDocument(data: document.serialized())
        #expect(edited.metadata.rating == 3)
        #expect(edited[.crs, "Table_\(declaredID)"] == document[.crs, "Table_\(declaredID)"])
    }

    @Test func convertsToCube() throws {
        let document = try XMPDocument(data: Data(contentsOf: localSample))
        let table = try #require(try document.rgbTable(id: declaredID))
        let cube = table.cubeData()
        #expect(lines(cube).count == 3 + 32 * 32 * 32)
        #expect(try RGBTable(cube: cube, primaries: .sRGB, gamma: .sRGB).samples == table.samples)
    }
}
