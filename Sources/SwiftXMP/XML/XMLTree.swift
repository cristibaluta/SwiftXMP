import Foundation

/// Errors thrown while reading XMP.
public enum XMPError: Error, Equatable, Sendable {
    case tooLarge
    case tooDeep
    case dtdNotAllowed
    case unsupportedEncoding
    case malformed(offset: Int, reason: String)
    /// Well-formed XML without an `rdf:RDF` element.
    case notXMP
    /// A `crs:Table_` value that can't be decoded, or a table with an unsupported layout.
    case invalidTable(reason: String)
    /// `.cube` text that can't be converted to a table.
    case invalidCube(reason: String)
    /// An `.acr` file with a layout we don't recognise.
    case invalidACR(reason: String)
    /// An XMP file that isn't a Camera Raw preset.
    case notPreset
}

enum XMLNamespaceURI {
    static let xml = "http://www.w3.org/XML/1998/namespace"
    static let xmlns = "http://www.w3.org/2000/xmlns/"
}

struct XMLAttributeNode: Sendable {
    let localName: String
    /// Resolved URI; nil for unprefixed attributes, namespace declarations and unbound prefixes.
    let namespaceURI: String?
    let isNamespaceDeclaration: Bool
    let value: String
    /// From the first character of the name to after the closing quote.
    let range: Range<Int>
    /// Inside the quotes.
    let valueRange: Range<Int>
    /// Whitespace between the previous token and the name.
    let leadingWhitespace: Range<Int>
    let quote: UInt8
}

struct XMLElementNode: Sendable {
    let qualifiedName: String
    let localName: String
    let namespaceURI: String?
    let attributes: [XMLAttributeNode]
    let parent: Int?
    var children: [Int] = []
    /// Decoded text and CDATA directly inside the element.
    var text: String = ""
    /// `<` to after `>`.
    let startTag: Range<Int>
    /// End of the qualified name inside the start tag.
    let nameEnd: Int
    /// Range of `/>` when the element is self-closing.
    let selfClose: Range<Int>?
    /// `</name>`; nil when self-closing.
    var endTag: Range<Int>?
    /// Prefix → URI for every namespace in scope ("" is the default namespace).
    let namespaces: [String: String]

    var range: Range<Int> { startTag.lowerBound..<(endTag?.upperBound ?? startTag.upperBound) }
    var content: Range<Int> { startTag.upperBound..<(endTag?.lowerBound ?? startTag.upperBound) }

    func attributeIndex(namespace: String, localName: String) -> Int? {
        attributes.firstIndex { $0.namespaceURI == namespace && $0.localName == localName }
    }
}

/// Element tree over UTF-8 bytes. Every node records where it sits in the source, so edits can patch bytes.
struct XMLTree: Sendable {
    static let maxSize = 64 * 1024 * 1024
    static let maxDepth = 256

    let bytes: [UInt8]
    private(set) var elements: [XMLElementNode] = []
    private(set) var root = 0

    init(bytes: [UInt8]) throws {
        guard bytes.count <= Self.maxSize else { throw XMPError.tooLarge }
        self.bytes = bytes
        try parse()
    }

    // MARK: - Tokenizer

    private mutating func parse() throws {
        let b = bytes
        let n = b.count
        var i = (n >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) ? 3 : 0
        var stack: [Int] = []
        var sawRoot = false

        func fail(_ reason: String, _ at: Int) -> XMPError { .malformed(offset: at, reason: reason) }

        func find(_ pattern: [UInt8], from start: Int) -> Int? {
            guard pattern.count <= n else { return nil }
            var j = start
            while j <= n - pattern.count {
                if b[j] == pattern[0] {
                    var k = 1
                    while k < pattern.count, b[j + k] == pattern[k] { k += 1 }
                    if k == pattern.count { return j }
                }
                j += 1
            }
            return nil
        }

        func hasPrefix(_ pattern: String, at j: Int) -> Bool {
            let p = Array(pattern.utf8)
            guard j + p.count <= n else { return false }
            for k in 0..<p.count where b[j + k] != p[k] { return false }
            return true
        }

        func readName(from start: Int) -> Int {
            var j = start
            while j < n, !Self.isNameTerminator(b[j]) { j += 1 }
            return j
        }

        func skipWhitespace(from start: Int) -> Int {
            var j = start
            while j < n, Self.isWhitespace(b[j]) { j += 1 }
            return j
        }

        while i < n {
            guard b[i] == UInt8(ascii: "<") else {
                // Text run
                let start = i
                while i < n, b[i] != UInt8(ascii: "<") { i += 1 }
                if let top = stack.last {
                    elements[top].text += try Self.decode(b, start..<i)
                } else if b[start..<i].contains(where: { !Self.isWhitespace($0) }) {
                    throw fail("text outside the root element", start)
                }
                continue
            }

            let next: UInt8 = i + 1 < n ? b[i + 1] : 0
            if next == UInt8(ascii: "!") {
                if hasPrefix("<!--", at: i) {
                    guard let end = find(Array("-->".utf8), from: i + 4) else { throw fail("unterminated comment", i) }
                    i = end + 3
                } else if hasPrefix("<![CDATA[", at: i) {
                    guard let end = find(Array("]]>".utf8), from: i + 9) else { throw fail("unterminated CDATA", i) }
                    guard let top = stack.last else { throw fail("CDATA outside the root element", i) }
                    elements[top].text += String(decoding: b[(i + 9)..<end], as: UTF8.self)
                    i = end + 3
                } else {
                    throw XMPError.dtdNotAllowed
                }
            } else if next == UInt8(ascii: "?") {
                guard let end = find(Array("?>".utf8), from: i + 2) else { throw fail("unterminated processing instruction", i) }
                i = end + 2
            } else if next == UInt8(ascii: "/") {
                let nameStart = i + 2
                let nameEnd = readName(from: nameStart)
                let close = skipWhitespace(from: nameEnd)
                guard close < n, b[close] == UInt8(ascii: ">") else { throw fail("malformed end tag", i) }
                guard let top = stack.popLast(),
                      b[nameStart..<nameEnd].elementsEqual(b[(elements[top].startTag.lowerBound + 1)..<elements[top].nameEnd]) else {
                    throw fail("unexpected end tag </\(String(decoding: b[nameStart..<nameEnd], as: UTF8.self))>", i)
                }
                elements[top].endTag = i..<(close + 1)
                i = close + 1
            } else {
                let tagStart = i
                let nameStart = i + 1
                let nameEnd = readName(from: nameStart)
                guard nameEnd > nameStart else { throw fail("missing element name", i) }
                if stack.isEmpty && sawRoot { throw fail("more than one root element", i) }

                var raw: [RawAttribute] = []
                var j = nameEnd
                var selfClose: Range<Int>?
                var declaresNamespace = false
                while true {
                    let wsStart = j
                    j = skipWhitespace(from: j)
                    guard j < n else { throw fail("unterminated start tag", tagStart) }
                    if b[j] == UInt8(ascii: ">") { j += 1; break }
                    if b[j] == UInt8(ascii: "/") {
                        guard j + 1 < n, b[j + 1] == UInt8(ascii: ">") else { throw fail("expected />", j) }
                        selfClose = j..<(j + 2)
                        j += 2
                        break
                    }
                    let attrStart = j
                    let attrNameEnd = readName(from: j)
                    guard attrNameEnd > attrStart else { throw fail("malformed attribute", j) }
                    j = skipWhitespace(from: attrNameEnd)
                    guard j < n, b[j] == UInt8(ascii: "=") else { throw fail("expected = after attribute name", j) }
                    j = skipWhitespace(from: j + 1)
                    guard j < n, b[j] == UInt8(ascii: "\"") || b[j] == UInt8(ascii: "'") else { throw fail("expected quote", j) }
                    let quote = b[j]
                    let valueStart = j + 1
                    var valueEnd = valueStart
                    while valueEnd < n, b[valueEnd] != quote {
                        if b[valueEnd] == UInt8(ascii: "<") { throw fail("< in attribute value", valueEnd) }
                        valueEnd += 1
                    }
                    guard valueEnd < n else { throw fail("unterminated attribute value", attrStart) }
                    let name = Self.splitName(b, attrStart..<attrNameEnd)
                    let isDeclaration = Self.equals(b, name.prefix ?? name.local, Self.xmlnsBytes)
                    declaresNamespace = declaresNamespace || isDeclaration
                    raw.append(RawAttribute(name: name, isDeclaration: isDeclaration,
                                            value: try Self.decode(b, valueStart..<valueEnd),
                                            range: attrStart..<(valueEnd + 1), valueRange: valueStart..<valueEnd,
                                            whitespace: wsStart..<attrStart, quote: quote))
                    j = valueEnd + 1
                }

                // Namespaces in scope
                let parent = stack.last
                var namespaces = parent.map { elements[$0].namespaces } ?? ["xml": XMLNamespaceURI.xml]
                if declaresNamespace {
                    for a in raw where a.isDeclaration {
                        let prefix = a.name.prefix == nil ? "" : String(decoding: b[a.name.local], as: UTF8.self)
                        namespaces[prefix] = a.value
                    }
                }

                let name = Self.splitName(b, nameStart..<nameEnd)
                // Consecutive attributes usually share a prefix: reuse the last lookup.
                var lastPrefix: Range<Int>?
                var lastURI: String?
                let attributes = raw.map { a -> XMLAttributeNode in
                    var uri: String?
                    if !a.isDeclaration, let p = a.name.prefix {
                        if let last = lastPrefix, b[last].elementsEqual(b[p]) {
                            uri = lastURI
                        } else {
                            uri = namespaces[String(decoding: b[p], as: UTF8.self)]
                            lastPrefix = p
                            lastURI = uri
                        }
                    }
                    return XMLAttributeNode(localName: String(decoding: b[a.name.local], as: UTF8.self),
                                            namespaceURI: uri, isNamespaceDeclaration: a.isDeclaration, value: a.value,
                                            range: a.range, valueRange: a.valueRange,
                                            leadingWhitespace: a.whitespace, quote: a.quote)
                }
                let prefix = name.prefix.map { String(decoding: b[$0], as: UTF8.self) } ?? ""
                let element = XMLElementNode(qualifiedName: String(decoding: b[nameStart..<nameEnd], as: UTF8.self),
                                             localName: String(decoding: b[name.local], as: UTF8.self),
                                             namespaceURI: namespaces[prefix],
                                             attributes: attributes, parent: parent,
                                             startTag: tagStart..<j, nameEnd: nameEnd,
                                             selfClose: selfClose, namespaces: namespaces)
                let index = elements.count
                elements.append(element)
                if let parent { elements[parent].children.append(index) } else { root = index; sawRoot = true }
                if selfClose == nil {
                    stack.append(index)
                    if stack.count > Self.maxDepth { throw XMPError.tooDeep }
                }
                i = j
            }
        }
        if let open = stack.last { throw fail("unclosed element <\(elements[open].qualifiedName)>", elements[open].startTag.lowerBound) }
        guard sawRoot else { throw fail("no root element", 0) }
    }

    // MARK: - Helpers

    static func isWhitespace(_ c: UInt8) -> Bool {
        c == 0x20 || c == 0x09 || c == 0x0A || c == 0x0D
    }

    private static func isNameTerminator(_ c: UInt8) -> Bool {
        isWhitespace(c) || c == UInt8(ascii: "=") || c == UInt8(ascii: ">") || c == UInt8(ascii: "/")
            || c == UInt8(ascii: "<") || c == UInt8(ascii: "\"") || c == UInt8(ascii: "'")
    }

    private struct RawAttribute {
        let name: (prefix: Range<Int>?, local: Range<Int>)
        let isDeclaration: Bool
        let value: String
        let range: Range<Int>
        let valueRange: Range<Int>
        let whitespace: Range<Int>
        let quote: UInt8
    }

    private static let xmlnsBytes = Array("xmlns".utf8)

    /// Prefix and local-name byte ranges of a qualified name.
    private static func splitName(_ b: [UInt8], _ range: Range<Int>) -> (prefix: Range<Int>?, local: Range<Int>) {
        guard let colon = b[range].firstIndex(of: UInt8(ascii: ":")) else { return (nil, range) }
        return (range.lowerBound..<colon, (colon + 1)..<range.upperBound)
    }

    private static func equals(_ b: [UInt8], _ range: Range<Int>, _ pattern: [UInt8]) -> Bool {
        range.count == pattern.count && b[range].elementsEqual(pattern)
    }

    /// Decodes UTF-8 and the five predefined entities plus character references.
    static func decode(_ b: [UInt8], _ range: Range<Int>) throws -> String {
        guard b[range].contains(UInt8(ascii: "&")) else { return String(decoding: b[range], as: UTF8.self) }
        var out: [UInt8] = []
        out.reserveCapacity(range.count)
        var i = range.lowerBound
        while i < range.upperBound {
            guard b[i] == UInt8(ascii: "&") else { out.append(b[i]); i += 1; continue }
            guard let semi = b[i..<range.upperBound].firstIndex(of: UInt8(ascii: ";")) else {
                throw XMPError.malformed(offset: i, reason: "unterminated entity")
            }
            let name = String(decoding: b[(i + 1)..<semi], as: UTF8.self)
            let replacement: String
            switch name {
            case "amp": replacement = "&"
            case "lt": replacement = "<"
            case "gt": replacement = ">"
            case "quot": replacement = "\""
            case "apos": replacement = "'"
            default:
                let scalar: UInt32?
                if name.hasPrefix("#x") || name.hasPrefix("#X") { scalar = UInt32(name.dropFirst(2), radix: 16) }
                else if name.hasPrefix("#") { scalar = UInt32(name.dropFirst(1)) }
                else { scalar = nil }
                guard let scalar, let u = Unicode.Scalar(scalar) else {
                    throw XMPError.malformed(offset: i, reason: "unknown entity &\(name);")
                }
                replacement = String(Character(u))
            }
            out.append(contentsOf: replacement.utf8)
            i = semi + 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    static func escapeAttribute(_ s: String, quote: UInt8 = UInt8(ascii: "\"")) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"" where quote == UInt8(ascii: "\""): out += "&quot;"
            case "'" where quote == UInt8(ascii: "'"): out += "&apos;"
            case "\n": out += "&#xA;"
            case "\r": out += "&#xD;"
            case "\t": out += "&#x9;"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }

    static func escapeText(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for c in s.unicodeScalars {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\r": out += "&#xD;"
            default: out.unicodeScalars.append(c)
            }
        }
        return out
    }
}
