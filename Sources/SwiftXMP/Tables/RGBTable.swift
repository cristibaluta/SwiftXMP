import CryptoKit
import Foundation

/// A Camera Raw 3D lookup table, stored in XMP as `crs:Table_<ID>` and used by profiles and looks.
///
/// Encoded form: base85 of (uncompressed size as UInt32 LE + zlib stream of the record).
/// Record, little-endian: kind 1, version 1, dimensions 3, divisions, then for every grid point
/// (red index outermost, blue fastest) three UInt16 outputs stored as differences from identity,
/// then primaries, gamma, gamut (UInt32) and the amount range (two Float64).
/// The ID is the MD5 of the record.
public struct RGBTable: Equatable, Sendable {
    public enum Primaries: UInt32, Sendable {
        case sRGB = 0, adobeRGB, proPhoto, displayP3, rec2020
    }

    public enum Gamma: UInt32, Sendable {
        case linear = 0, sRGB, gamma1_8, gamma2_2, rec2020
    }

    public enum Gamut: UInt32, Sendable {
        case clip = 0, extend
    }

    /// Grid points per axis. Camera Raw writes 32.
    public let divisions: Int
    /// Outputs in 0...65535, three per grid point; red index outermost, blue fastest.
    public let samples: [UInt16]
    public var primaries: Primaries
    public var gamma: Gamma
    public var gamut: Gamut
    /// The range of the look's Amount slider (Camera Raw writes 0...2).
    public var minAmount: Double
    public var maxAmount: Double

    /// Camera Raw writes 32. Its identity rounding overflows 16 bits for 2, so that size is refused.
    static let divisionLimit = 3...64
    private static let maxEncodedSize = 16 + 64 * 64 * 64 * 6 + 28

    public init(divisions: Int,
                samples: [UInt16],
                primaries: Primaries = .sRGB,
                gamma: Gamma = .sRGB,
                gamut: Gamut = .clip,
                minAmount: Double = 0,
                maxAmount: Double = 2) throws {
        guard Self.divisionLimit.contains(divisions) else {
            throw XMPError.invalidTable(reason: "\(divisions) divisions")
        }
        guard samples.count == divisions * divisions * divisions * 3 else {
            throw XMPError.invalidTable(reason: "\(samples.count) samples for \(divisions) divisions")
        }
        self.divisions = divisions
        self.samples = samples
        self.primaries = primaries
        self.gamma = gamma
        self.gamut = gamut
        self.minAmount = minAmount
        self.maxAmount = maxAmount
    }

    /// A table that leaves every colour unchanged.
    public static func identity(divisions: Int = 32) throws -> RGBTable {
        guard divisionLimit.contains(divisions) else {
            throw XMPError.invalidTable(reason: "\(divisions) divisions")
        }
        let values = identityValues(divisions)
        var samples: [UInt16] = []
        samples.reserveCapacity(divisions * divisions * divisions * 3)
        for r in 0..<divisions {
            for g in 0..<divisions {
                for b in 0..<divisions {
                    samples += [values[r], values[g], values[b]]
                }
            }
        }
        return try RGBTable(divisions: divisions, samples: samples)
    }

    /// Output for grid point (r, g, b).
    public subscript(r: Int, g: Int, b: Int) -> (red: UInt16, green: UInt16, blue: UInt16) {
        let k = ((r * divisions + g) * divisions + b) * 3
        return (samples[k], samples[k + 1], samples[k + 2])
    }

    // MARK: - Adobe encoding

    /// Decodes a `crs:Table_<ID>` value.
    public init(adobeEncoded string: String) throws {
        try self.init(adobeBytes: Base85.decode(string))
    }

    /// Decodes the bytes behind a `crs:Table_<ID>` value, which is also how `.acr` files store tables:
    /// uncompressed size as UInt32 LE, then a zlib stream.
    init(adobeBytes bytes: [UInt8]) throws {
        guard bytes.count > 4 else {
            throw XMPError.invalidTable(reason: "too short")
        }
        let size = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16 | Int(bytes[3]) << 24
        guard size <= Self.maxEncodedSize else {
            throw XMPError.invalidTable(reason: "record of \(size) bytes")
        }
        try self.init(record: Zlib.decompress(bytes[4...], size: size))
    }

    /// The `crs:Table_<ID>` value. Byte-identical to Camera Raw's for tables it wrote.
    public func adobeEncoded() throws -> String {
        let record = record()
        let size = UInt32(record.count)
        let prefix = (0..<4).map { UInt8(truncatingIfNeeded: size >> (8 * $0)) }
        return try Base85.encode(prefix + Zlib.compress(record))
    }

    /// MD5 of the record, uppercase hex: the ID Camera Raw uses in `crs:Table_<ID>` and `crs:RGBTable`.
    public var fingerprint: String {
        Insecure.MD5.hash(data: record()).map { hex($0) }.joined()
    }

    // MARK: - Record

    init(record bytes: [UInt8]) throws {
        var reader = Reader(bytes: bytes)
        guard try reader.uint32() == 1 else {
            throw XMPError.invalidTable(reason: "unknown kind")
        }
        let version = try reader.uint32()
        guard version == 1 else {
            throw XMPError.invalidTable(reason: "version \(version)")
        }
        let dimensions = try reader.uint32()
        guard dimensions == 3 else {
            throw XMPError.invalidTable(reason: "\(dimensions)D tables are not supported")
        }
        let divisions = Int(try reader.uint32())
        guard Self.divisionLimit.contains(divisions) else {
            throw XMPError.invalidTable(reason: "\(divisions) divisions")
        }
        let values = Self.identityValues(divisions)
        var samples = [UInt16](repeating: 0, count: divisions * divisions * divisions * 3)
        try reader.require(samples.count * 2)
        var k = 0
        for r in 0..<divisions {
            for g in 0..<divisions {
                for b in 0..<divisions {
                    samples[k] = reader.uint16Unchecked() &+ values[r]
                    samples[k + 1] = reader.uint16Unchecked() &+ values[g]
                    samples[k + 2] = reader.uint16Unchecked() &+ values[b]
                    k += 3
                }
            }
        }
        // The trailing fields are optional in older records.
        let primaries = try reader.isAtEnd ? .sRGB : Self.enumValue(Primaries.self, reader.uint32(), "primaries")
        let gamma = try reader.isAtEnd ? .sRGB : Self.enumValue(Gamma.self, reader.uint32(), "gamma")
        let gamut = try reader.isAtEnd ? .clip : Self.enumValue(Gamut.self, reader.uint32(), "gamut")
        let minAmount = try reader.isAtEnd ? 0 : reader.float64()
        let maxAmount = try reader.isAtEnd ? 2 : reader.float64()
        guard reader.isAtEnd else {
            throw XMPError.invalidTable(reason: "unexpected trailing data")
        }
        try self.init(divisions: divisions, samples: samples, primaries: primaries, gamma: gamma,
                      gamut: gamut, minAmount: minAmount, maxAmount: maxAmount)
    }

    func record() -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(16 + samples.count * 2 + 28)
        func put32(_ v: UInt32) {
            for i in 0..<4 {
                out.append(UInt8(truncatingIfNeeded: v >> (8 * i)))
            }
        }
        func put16(_ v: UInt16) {
            out.append(UInt8(truncatingIfNeeded: v))
            out.append(UInt8(truncatingIfNeeded: v >> 8))
        }
        put32(1)
        put32(1)
        put32(3)
        put32(UInt32(divisions))
        let values = Self.identityValues(divisions)
        var k = 0
        for r in 0..<divisions {
            for g in 0..<divisions {
                for b in 0..<divisions {
                    put16(samples[k] &- values[r])
                    put16(samples[k + 1] &- values[g])
                    put16(samples[k + 2] &- values[b])
                    k += 3
                }
            }
        }
        put32(primaries.rawValue)
        put32(gamma.rawValue)
        put32(gamut.rawValue)
        for v in [minAmount, maxAmount] {
            let bits = v.bitPattern
            for i in 0..<8 {
                out.append(UInt8(truncatingIfNeeded: bits >> (8 * i)))
            }
        }
        return out
    }

    /// Identity output for each grid index, rounded as Camera Raw does.
    static func identityValues(_ divisions: Int) -> [UInt16] {
        (0..<divisions).map { UInt16(($0 * 0xFFFF + divisions / 2) / (divisions - 1)) }
    }

    private static func enumValue<T: RawRepresentable>(_ type: T.Type, _ raw: UInt32, _ name: String) throws -> T
    where T.RawValue == UInt32 {
        guard let value = T(rawValue: raw) else {
            throw XMPError.invalidTable(reason: "\(name) \(raw)")
        }
        return value
    }
}

private func hex(_ byte: UInt8) -> String {
    let digits = Array("0123456789ABCDEF")
    return String([digits[Int(byte >> 4)], digits[Int(byte & 0xF)]])
}

/// Little-endian reader that throws instead of reading past the end.
private struct Reader {
    let bytes: [UInt8]
    var offset = 0

    var isAtEnd: Bool { offset == bytes.count }

    func require(_ count: Int) throws {
        guard bytes.count - offset >= count else {
            throw XMPError.invalidTable(reason: "truncated record")
        }
    }

    mutating func uint16Unchecked() -> UInt16 {
        defer { offset += 2 }
        return UInt16(bytes[offset]) | UInt16(bytes[offset + 1]) << 8
    }

    mutating func uint32() throws -> UInt32 {
        try require(4)
        defer { offset += 4 }
        return (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
    }

    mutating func float64() throws -> Double {
        try require(8)
        defer { offset += 8 }
        return Double(bitPattern: (0..<8).reduce(0) { $0 | UInt64(bytes[offset + $1]) << (8 * $1) })
    }
}
