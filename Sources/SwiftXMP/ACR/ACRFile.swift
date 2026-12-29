import Foundation

/// A Camera Raw `.acr` companion file: large data that doesn't fit in the `.xmp`, such as look tables.
///
/// Layout, little-endian, observed in files written by Camera Raw 15–17:
///
///     0   "ACR\0"
///     4   UInt32 version (1)
///     8   4 bytes: raw file type, such as "ORF\0" (zero in Camera Raw's own defaults)
///     12  UInt32 entry count, UInt32 0
///     20  per entry, 32 bytes: MD5 (16), UInt64 length, UInt64 offset
///     ... blocks: UInt32 uncompressed size + zlib stream, padded
///
/// Entries are keyed by their MD5, the ID used by `crs:RGBTable`. Read-only for now.
public struct ACRFile: Sendable {
    public struct Entry: Sendable {
        /// Uppercase hex MD5 of the uncompressed data.
        public let id: String
        /// Size prefix and zlib stream, as stored.
        public let block: Data
    }

    public let version: UInt32
    public let entries: [Entry]

    private static let maxEntries = 1024

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        func uint32(_ offset: Int) -> UInt32 {
            (0..<4).reduce(0) { $0 | UInt32(bytes[offset + $1]) << (8 * $1) }
        }
        func uint64(_ offset: Int) -> UInt64 {
            (0..<8).reduce(0) { $0 | UInt64(bytes[offset + $1]) << (8 * $1) }
        }
        guard bytes.count >= 20, bytes[0..<4] == [0x41, 0x43, 0x52, 0x00] else {
            throw XMPError.invalidACR(reason: "not an .acr file")
        }
        version = uint32(4)
        guard version == 1 else {
            throw XMPError.invalidACR(reason: "version \(version)")
        }
        let count = Int(uint32(12))
        guard count <= Self.maxEntries, bytes.count >= 20 + count * 32 else {
            throw XMPError.invalidACR(reason: "\(count) entries")
        }
        var entries: [Entry] = []
        for i in 0..<count {
            let base = 20 + i * 32
            let id = bytes[base..<(base + 16)].map { String(format: "%02X", $0) }.joined()
            let length = uint64(base + 16)
            let offset = uint64(base + 24)
            guard offset <= UInt64(bytes.count), length <= UInt64(bytes.count) - offset, length > 4 else {
                throw XMPError.invalidACR(reason: "entry \(i) out of range")
            }
            let start = data.startIndex + Int(offset)
            entries.append(Entry(id: id, block: data[start..<(start + Int(length))]))
        }
        self.entries = entries
    }

    public var ids: [String] {
        entries.map(\.id)
    }

    /// The table with this ID; nil when there is none. Throws when the entry isn't an RGB table.
    public func rgbTable(id: String) throws -> RGBTable? {
        guard let entry = entries.first(where: { $0.id.caseInsensitiveCompare(id) == .orderedSame }) else {
            return nil
        }
        return try RGBTable(adobeBytes: [UInt8](entry.block))
    }
}
