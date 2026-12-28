import Foundation

/// An XMP namespace, identified by URI. Prefixes don't matter: `xap:` and `xmp:` with the same URI are equal.
public struct XMPNamespace: Hashable, Sendable {
    public let uri: String

    public init(_ uri: String) {
        self.uri = uri
    }

    public static let rdf = XMPNamespace("http://www.w3.org/1999/02/22-rdf-syntax-ns#")
    public static let xmp = XMPNamespace("http://ns.adobe.com/xap/1.0/")
    public static let xmpMM = XMPNamespace("http://ns.adobe.com/xap/1.0/mm/")
    public static let xmpRights = XMPNamespace("http://ns.adobe.com/xap/1.0/rights/")
    public static let stEvt = XMPNamespace("http://ns.adobe.com/xap/1.0/sType/ResourceEvent#")
    public static let tiff = XMPNamespace("http://ns.adobe.com/tiff/1.0/")
    public static let exif = XMPNamespace("http://ns.adobe.com/exif/1.0/")
    public static let exifEX = XMPNamespace("http://cipa.jp/exif/1.0/")
    public static let aux = XMPNamespace("http://ns.adobe.com/exif/1.0/aux/")
    public static let dc = XMPNamespace("http://purl.org/dc/elements/1.1/")
    public static let photoshop = XMPNamespace("http://ns.adobe.com/photoshop/1.0/")
    public static let crd = XMPNamespace("http://ns.adobe.com/camera-raw-defaults/1.0/")
    public static let crs = XMPNamespace("http://ns.adobe.com/camera-raw-settings/1.0/")

    /// Prefix used when a declaration has to be added.
    var preferredPrefix: String {
        Self.knownPrefixes[uri] ?? "ns"
    }

    private static let knownPrefixes: [String: String] = [
        rdf.uri: "rdf", xmp.uri: "xmp", xmpMM.uri: "xmpMM", xmpRights.uri: "xmpRights", stEvt.uri: "stEvt",
        tiff.uri: "tiff", exif.uri: "exif", exifEX.uri: "exifEX", aux.uri: "aux", dc.uri: "dc",
        photoshop.uri: "photoshop", crd.uri: "crd", crs.uri: "crs"
    ]
}

/// A property or structure field name.
public struct XMPName: Hashable, Sendable {
    public let namespace: XMPNamespace
    public let name: String

    public init(_ namespace: XMPNamespace, _ name: String) {
        self.namespace = namespace
        self.name = name
    }

    /// Hashes the URI length instead of the URI: namespaces are few, local names carry the entropy.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(namespace.uri.utf8.count)
    }
}

/// An XMP value. Text is kept exactly as written in the file (`+0.30`, `False`, `""`).
public enum XMPValue: Equatable, Hashable, Sendable {
    case text(String)
    case seq([XMPValue])
    case bag([XMPValue])
    /// Language → text, for example `["x-default": "© 2024"]`.
    case alt([String: String])
    case structure([XMPName: XMPValue])

    public var text: String? {
        if case .text(let s) = self { return s }
        return nil
    }

    /// Items of a `seq` or `bag`.
    public var items: [XMPValue]? {
        switch self {
        case .seq(let items), .bag(let items): return items
        default: return nil
        }
    }

    public subscript(field: XMPName) -> XMPValue? {
        if case .structure(let fields) = self { return fields[field] }
        return nil
    }
}
