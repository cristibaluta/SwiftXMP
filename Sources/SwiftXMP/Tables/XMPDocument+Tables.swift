import Foundation

extension XMPDocument {
    /// IDs of the tables stored as `crs:Table_<ID>`, in no particular order.
    public var rgbTableIDs: [String] {
        values.keys.compactMap { key in
            key.namespace == .crs && key.name.hasPrefix("Table_") ? String(key.name.dropFirst(6)) : nil
        }
    }

    /// The table stored as `crs:Table_<id>`; nil when there is none. `id` is the ID as written,
    /// which can differ from the table's `fingerprint`.
    public func rgbTable(id: String) throws -> RGBTable? {
        guard let value = self[.crs, "Table_\(id)"] else {
            return nil
        }
        guard let text = value.text else {
            throw XMPError.invalidTable(reason: "crs:Table_\(id) is not text")
        }
        return try RGBTable(adobeEncoded: text)
    }

    /// Stores `table` as `crs:Table_<fingerprint>` and returns the fingerprint.
    /// References (`crs:RGBTable` in a look or profile) are left to the caller.
    @discardableResult
    public mutating func addRGBTable(_ table: RGBTable) throws -> String {
        let id = table.fingerprint
        self[.crs, "Table_\(id)"] = .text(try table.adobeEncoded())
        return id
    }
}
