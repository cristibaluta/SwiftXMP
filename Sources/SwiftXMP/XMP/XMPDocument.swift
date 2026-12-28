import Foundation

/// An XMP packet or sidecar. Reads every property, grouped by namespace, and saves by patching
/// only the bytes that changed: everything else in the file stays exactly as it was.
public struct XMPDocument: Sendable {
    enum Encoding: Sendable, Equatable {
        case utf8
        case utf16(bigEndian: Bool, byteOrderMark: Bool)
    }

    let original: Data
    let encoding: Encoding
    let tree: XMLTree
    let model: RDFModel
    private(set) var values: [XMPName: XMPValue]
    /// New keys in the order they were first set.
    private(set) var addedOrder: [XMPName] = []

    public init(data: Data) throws {
        guard data.count <= XMLTree.maxSize else { throw XMPError.tooLarge }
        let (bytes, encoding) = try Self.utf8Bytes(of: data)
        self.original = data
        self.encoding = encoding
        self.tree = try XMLTree(bytes: bytes)
        self.model = try RDFReader.read(tree)
        self.values = model.entries.mapValues(\.value)
    }

    /// A new sidecar with `xmp:CreateDate`, `xmp:ModifyDate` and `xmp:MetadataDate` set to `now`.
    public static func empty(now: Date = Date()) -> XMPDocument {
        // The template is constant and well-formed.
        try! XMPDocument(data: Data(template(now: now).utf8))
    }

    /// Every top-level property in `namespace`, keyed by local name.
    public func properties(in namespace: XMPNamespace) -> [String: XMPValue] {
        var result: [String: XMPValue] = [:]
        for (key, value) in values where key.namespace == namespace {
            result[key.name] = value
        }
        return result
    }

    /// Namespaces that have at least one property.
    public var namespaces: Set<XMPNamespace> {
        Set(values.keys.map(\.namespace))
    }

    /// Setting `nil` removes the property.
    public subscript(namespace: XMPNamespace, name: String) -> XMPValue? {
        get { values[XMPName(namespace, name)] }
        set { self[XMPName(namespace, name)] = newValue }
    }

    public subscript(name: XMPName) -> XMPValue? {
        get { values[name] }
        set {
            if newValue != nil, model.entries[name] == nil, !addedOrder.contains(name) {
                addedOrder.append(name)
            }
            values[name] = newValue
        }
    }

    /// True when a property differs from the file.
    public var hasChanges: Bool {
        hasChanges(ignoring: nil)
    }

    /// The file with the changes applied. Unchanged documents return the original bytes.
    /// Any change also sets `xmp:MetadataDate` to `now`, unless it was set explicitly.
    public func serialized(now: Date = Date()) -> Data {
        let metadataDate = XMPName(.xmp, "MetadataDate")
        guard hasChanges else { return original }
        var values = self.values
        var addedOrder = self.addedOrder
        if hasChanges(ignoring: metadataDate), values[metadataDate] == model.entries[metadataDate]?.value {
            values[metadataDate] = .text(Self.dateString(now))
            if model.entries[metadataDate] == nil { addedOrder.append(metadataDate) }
        }
        var writer = XMPWriter(tree: tree, model: model, values: values, addedOrder: addedOrder)
        return encode(writer.patchedBytes())
    }

    private func hasChanges(ignoring ignored: XMPName?) -> Bool {
        for (key, entry) in model.entries where key != ignored && values[key] != entry.value { return true }
        for key in values.keys where key != ignored && model.entries[key] == nil { return true }
        return false
    }

    // MARK: - Dates

    static func dateString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withTimeZone, .withColonSeparatorInTimeZone]
        formatter.timeZone = TimeZone.current
        return formatter.string(from: date)
    }

    private static func template(now: Date) -> String {
        let date = dateString(now)
        return """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:tiff="http://ns.adobe.com/tiff/1.0/"
            xmlns:exif="http://ns.adobe.com/exif/1.0/"
            xmlns:dc="http://purl.org/dc/elements/1.1/"
            xmlns:aux="http://ns.adobe.com/exif/1.0/aux/"
            xmlns:exifEX="http://cipa.jp/exif/1.0/"
            xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
            xmlns:xmpMM="http://ns.adobe.com/xap/1.0/mm/"
            xmlns:stEvt="http://ns.adobe.com/xap/1.0/sType/ResourceEvent#"
            xmlns:crd="http://ns.adobe.com/camera-raw-defaults/1.0/"
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
           xmp:CreatorTool=""
           xmp:ModifyDate="\(date)"
           xmp:CreateDate="\(date)"
           xmp:MetadataDate="\(date)">
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>

        """
    }

    // MARK: - Encoding

    private static func utf8Bytes(of data: Data) throws -> ([UInt8], Encoding) {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { return (bytes, .utf8) }
        let encoding: Encoding
        switch (bytes[0], bytes[1]) {
        case (0xFE, 0xFF): encoding = .utf16(bigEndian: true, byteOrderMark: true)
        case (0xFF, 0xFE): encoding = .utf16(bigEndian: false, byteOrderMark: true)
        case (0x00, let b) where b != 0: encoding = .utf16(bigEndian: true, byteOrderMark: false)
        case (let a, 0x00) where a != 0: encoding = .utf16(bigEndian: false, byteOrderMark: false)
        default: return (bytes, .utf8)
        }
        guard case .utf16(let bigEndian, let bom) = encoding,
              let string = String(data: bom ? data.dropFirst(2) : data,
                                  encoding: bigEndian ? .utf16BigEndian : .utf16LittleEndian) else {
            throw XMPError.unsupportedEncoding
        }
        return (Array(string.utf8), encoding)
    }

    private func encode(_ bytes: [UInt8]) -> Data {
        switch encoding {
        case .utf8:
            return Data(bytes)
        case .utf16(let bigEndian, let bom):
            let string = String(decoding: bytes, as: UTF8.self)
            var data = Data()
            if bom { data.append(contentsOf: bigEndian ? [0xFE, 0xFF] : [0xFF, 0xFE]) }
            data.append(string.data(using: bigEndian ? .utf16BigEndian : .utf16LittleEndian) ?? Data())
            return data
        }
    }
}
