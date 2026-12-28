import Foundation

/// Builds the saved file by patching the original bytes. Untouched properties keep their exact bytes.
struct XMPWriter {
    private struct Patch {
        let range: Range<Int>
        let bytes: [UInt8]
        let order: Int
    }

    private let tree: XMLTree
    private let model: RDFModel
    private let values: [XMPName: XMPValue]
    private let addedOrder: [XMPName]
    private let bytes: [UInt8]
    private let newline: String

    private var patches: [Patch] = []
    /// Namespace declarations added per scope element: prefix → URI.
    private var declared: [Int: [String: String]] = [:]
    /// Declaration prefixes per scope, in the order they were added.
    private var declaredOrder: [Int: [String]] = [:]
    /// Serialized property elements to add, per description.
    private var addedElements: [Int: [String]] = [:]
    /// Properties for a new description, when the file has none.
    private var newDescription: [(XMPName, XMPValue)] = []

    init(tree: XMLTree, model: RDFModel, values: [XMPName: XMPValue], addedOrder: [XMPName]) {
        self.tree = tree
        self.model = model
        self.values = values
        self.addedOrder = addedOrder
        self.bytes = tree.bytes
        self.newline = Self.contains(tree.bytes, "\r\n") ? "\r\n" : "\n"
    }

    mutating func patchedBytes() -> [UInt8] {
        for key in model.order {
            guard let entry = model.entries[key] else { continue }
            let value = values[key]
            guard value != entry.value else { continue }
            guard let value else {
                remove(entry)
                continue
            }
            if let leafPatches = inPlace(old: entry.value, new: value, location: entry.location) {
                leafPatches.forEach { patch($0.0, $0.1) }
                continue
            }
            switch entry.form {
            case .element(let e):
                ensureNamespaces(key, value, in: entry.description)
                let indent = indentation(at: tree.elements[e].startTag.lowerBound)
                patch(tree.elements[e].range, serialize(key, value, indent: indent, scope: entry.description))
            case .attribute:
                remove(entry)
                add(key, value, to: entry.description)
            }
        }
        for key in addedOrder where model.entries[key] == nil {
            guard let value = values[key] else { continue }
            add(key, value, to: targetDescription(for: key.namespace))
        }
        flushAddedElements()
        flushNewDescription()
        return apply()
    }

    // MARK: - Edits

    private mutating func patch(_ range: Range<Int>, _ text: String) {
        patches.append(Patch(range: range, bytes: Array(text.utf8), order: patches.count))
    }

    private mutating func remove(_ entry: PropertyEntry) {
        switch entry.form {
        case .attribute(let i):
            let attribute = tree.elements[entry.description].attributes[i]
            patch(attribute.leadingWhitespace.lowerBound..<attribute.range.upperBound, "")
        case .element(let e):
            let range = tree.elements[e].range
            patch(lineStart(before: range.lowerBound)..<range.upperBound, "")
        }
    }

    /// Text patches when `new` has the same shape as `old`; nil when the element must be rewritten.
    private func inPlace(old: XMPValue, new: XMPValue, location: ValueLocation) -> [(Range<Int>, String)]? {
        switch (old, new, location) {
        case (.text(let a), .text(let b), .text(let leaf)):
            if a == b { return [] }
            switch leaf {
            case .attribute(let e, let i):
                let attribute = tree.elements[e].attributes[i]
                return [(attribute.valueRange, XMLTree.escapeAttribute(b, quote: attribute.quote))]
            case .elementText(let e):
                let element = tree.elements[e]
                guard element.selfClose == nil, element.children.isEmpty else { return nil }
                return [(element.content, XMLTree.escapeText(b))]
            }
        case (.seq(let a), .seq(let b), .array(let locations)), (.bag(let a), .bag(let b), .array(let locations)):
            guard a.count == b.count, locations.count == a.count else { return nil }
            var result: [(Range<Int>, String)] = []
            for i in a.indices {
                guard let p = inPlace(old: a[i], new: b[i], location: locations[i]) else { return nil }
                result += p
            }
            return result
        case (.alt(let a), .alt(let b), .alt(let locations)):
            guard Set(a.keys) == Set(b.keys) else { return nil }
            var result: [(Range<Int>, String)] = []
            for (lang, text) in a {
                guard let location = locations[lang],
                      let p = inPlace(old: .text(text), new: .text(b[lang]!), location: location) else { return nil }
                result += p
            }
            return result
        case (.structure(let a), .structure(let b), .structure(let locations)):
            guard Set(a.keys) == Set(b.keys) else { return nil }
            var result: [(Range<Int>, String)] = []
            for (name, value) in a {
                guard let location = locations[name],
                      let p = inPlace(old: value, new: b[name]!, location: location) else { return nil }
                result += p
            }
            return result
        default:
            return nil
        }
    }

    private mutating func add(_ key: XMPName, _ value: XMPValue, to description: Int?) {
        guard let d = description else {
            newDescription.append((key, value))
            return
        }
        ensureNamespaces(key, value, in: d)
        if case .text(let text) = value {
            insertAttribute(qualifiedName(key, scope: d), text, in: d, namespace: key.namespace.uri)
        } else {
            addedElements[d, default: []].append(serialize(key, value, indent: childIndent(of: d), scope: d))
        }
    }

    /// The description holding other properties of `namespace`, else the first one declaring it, else the first.
    private func targetDescription(for namespace: XMPNamespace) -> Int? {
        guard let first = model.descriptions.first else { return nil }
        if let key = model.order.first(where: { $0.namespace == namespace }) {
            return model.entries[key]?.description
        }
        return model.descriptions.first { tree.elements[$0].namespaces.values.contains(namespace.uri) } ?? first
    }

    private mutating func insertAttribute(_ name: String, _ value: String, in d: Int, namespace: String?) {
        let element = tree.elements[d]
        let reference = namespace.flatMap { uri in element.attributes.last { $0.namespaceURI == uri } }
            ?? element.attributes.last
        let text = "\(name)=\"\(XMLTree.escapeAttribute(value))\""
        if let reference {
            let separator = reference.leadingWhitespace.isEmpty ? " " : string(reference.leadingWhitespace)
            let at = reference.range.upperBound
            patch(at..<at, separator + text)
        } else {
            patch(element.nameEnd..<element.nameEnd, " " + text)
        }
    }

    private mutating func flushAddedElements() {
        for d in addedElements.keys.sorted() {
            let element = tree.elements[d]
            let indent = childIndent(of: d)
            let body = addedElements[d]!.map { newline + indent + $0 }.joined()
            if let selfClose = element.selfClose {
                let closing = newline + indentation(at: element.startTag.lowerBound) + "</\(element.qualifiedName)>"
                patch(selfClose, ">" + body + closing)
            } else {
                let at = trailingWhitespaceStart(of: element)
                patch(at..<at, body)
            }
        }
    }

    private mutating func flushNewDescription() {
        guard !newDescription.isEmpty else { return }
        let scope = model.rdf
        for (key, value) in newDescription { ensureNamespaces(key, value, in: scope) }
        let rdfElement = tree.elements[scope]
        let rdfIndent = indentation(at: rdfElement.startTag.lowerBound)
        let indent = rdfIndent + " "
        let attributeIndent = indent + "  "
        var tag = "<\(prefix(for: XMPNamespace.rdf.uri, scope: scope)):Description \(prefix(for: XMPNamespace.rdf.uri, scope: scope)):about=\"\""
        for p in declaredOrder[scope] ?? [] {
            tag += newline + attributeIndent + "xmlns:\(p)=\"\(XMLTree.escapeAttribute(declared[scope]![p]!))\""
        }
        var children: [String] = []
        for (key, value) in newDescription {
            if case .text(let text) = value {
                tag += newline + attributeIndent + "\(qualifiedName(key, scope: scope))=\"\(XMLTree.escapeAttribute(text))\""
            } else {
                children.append(newline + indent + " " + serialize(key, value, indent: indent + " ", scope: scope))
            }
        }
        let description: String
        if children.isEmpty {
            description = tag + "/>"
        } else {
            description = tag + ">" + children.joined() + newline + indent
                + "</\(prefix(for: XMPNamespace.rdf.uri, scope: scope)):Description>"
        }
        if let selfClose = rdfElement.selfClose {
            patch(selfClose, ">" + newline + indent + description + newline + rdfIndent + "</\(rdfElement.qualifiedName)>")
        } else {
            let at = trailingWhitespaceStart(of: rdfElement)
            patch(at..<at, newline + indent + description)
        }
    }

    private func apply() -> [UInt8] {
        let sorted = patches.sorted {
            ($0.range.lowerBound, $0.range.isEmpty ? 0 : 1, $0.order) < ($1.range.lowerBound, $1.range.isEmpty ? 0 : 1, $1.order)
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + 256)
        var cursor = 0
        for p in sorted {
            guard p.range.lowerBound >= cursor else { continue }
            out += bytes[cursor..<p.range.lowerBound]
            out += p.bytes
            cursor = p.range.upperBound
        }
        out += bytes[cursor...]
        return out
    }

    // MARK: - Namespaces

    private mutating func ensureNamespaces(_ key: XMPName, _ value: XMPValue, in scope: Int) {
        ensureNamespace(key.namespace, in: scope)
        switch value {
        case .text, .alt:
            break
        case .seq(let items), .bag(let items):
            for item in items { ensureNamespaces(in: item, scope: scope) }
        case .structure:
            ensureNamespaces(in: value, scope: scope)
        }
    }

    private mutating func ensureNamespaces(in value: XMPValue, scope: Int) {
        switch value {
        case .text, .alt:
            break
        case .seq(let items), .bag(let items):
            for item in items { ensureNamespaces(in: item, scope: scope) }
        case .structure(let fields):
            for (name, field) in fields {
                ensureNamespace(name.namespace, in: scope)
                ensureNamespaces(in: field, scope: scope)
            }
        }
    }

    private mutating func ensureNamespace(_ namespace: XMPNamespace, in scope: Int) {
        guard existingPrefix(for: namespace.uri, scope: scope) == nil else { return }
        let inScope = tree.elements[scope].namespaces
        let base = namespace.preferredPrefix
        var candidate = base
        var n = 1
        while inScope[candidate] != nil || declared[scope]?[candidate] != nil {
            candidate = "\(base)\(n)"
            n += 1
        }
        declared[scope, default: [:]][candidate] = namespace.uri
        declaredOrder[scope, default: []].append(candidate)
        if scope != model.rdf {
            let element = tree.elements[scope]
            let reference = element.attributes.last { $0.isNamespaceDeclaration } ?? element.attributes.last
            let text = "xmlns:\(candidate)=\"\(XMLTree.escapeAttribute(namespace.uri))\""
            if let reference {
                let separator = reference.leadingWhitespace.isEmpty ? " " : string(reference.leadingWhitespace)
                patch(reference.range.upperBound..<reference.range.upperBound, separator + text)
            } else {
                patch(element.nameEnd..<element.nameEnd, " " + text)
            }
        }
    }

    private func existingPrefix(for uri: String, scope: Int) -> String? {
        let inScope = tree.elements[scope].namespaces
        let preferred = XMPNamespace(uri).preferredPrefix
        if inScope[preferred] == uri { return preferred }
        if let p = inScope.filter({ !$0.key.isEmpty && $0.value == uri }).keys.min() { return p }
        return declared[scope]?.first { $0.value == uri }?.key
    }

    private func prefix(for uri: String, scope: Int) -> String {
        existingPrefix(for: uri, scope: scope) ?? XMPNamespace(uri).preferredPrefix
    }

    private func qualifiedName(_ name: XMPName, scope: Int) -> String {
        "\(prefix(for: name.namespace.uri, scope: scope)):\(name.name)"
    }

    // MARK: - Serialization

    /// A property element, Adobe style, with nested lines indented one space per level.
    private func serialize(_ name: XMPName, _ value: XMPValue, indent: String, scope: Int) -> String {
        serialize(qualifiedName: qualifiedName(name, scope: scope), value, indent: indent, scope: scope)
    }

    private func serialize(qualifiedName q: String, _ value: XMPValue, indent: String, scope: Int, attributes: String = "") -> String {
        let rdf = prefix(for: XMPNamespace.rdf.uri, scope: scope)
        let i1 = indent + " "
        let i2 = i1 + " "
        switch value {
        case .text(let text):
            return "<\(q)\(attributes)>\(XMLTree.escapeText(text))</\(q)>"
        case .seq(let items), .bag(let items):
            let kind = if case .seq = value { "Seq" } else { "Bag" }
            guard !items.isEmpty else {
                return "<\(q)\(attributes)>" + newline + i1 + "<\(rdf):\(kind)/>" + newline + indent + "</\(q)>"
            }
            var out = "<\(q)\(attributes)>" + newline + i1 + "<\(rdf):\(kind)>"
            for item in items {
                out += newline + i2 + serialize(qualifiedName: "\(rdf):li", item, indent: i2, scope: scope)
            }
            return out + newline + i1 + "</\(rdf):\(kind)>" + newline + indent + "</\(q)>"
        case .alt(let texts):
            let languages = texts.keys.sorted { ($0 == "x-default" ? 0 : 1, $0) < ($1 == "x-default" ? 0 : 1, $1) }
            var out = "<\(q)\(attributes)>" + newline + i1 + "<\(rdf):Alt>"
            for lang in languages {
                out += newline + i2 + "<\(rdf):li xml:lang=\"\(XMLTree.escapeAttribute(lang))\">"
                    + XMLTree.escapeText(texts[lang]!) + "</\(rdf):li>"
            }
            return out + newline + i1 + "</\(rdf):Alt>" + newline + indent + "</\(q)>"
        case .structure(let fields):
            let named = fields.map { (qualifiedName($0.key, scope: scope), $0.value) }.sorted { $0.0 < $1.0 }
            let simple = named.compactMap { field in field.1.text.map { (field.0, $0) } }
            let complex = named.filter { $0.1.text == nil }
            if complex.isEmpty {
                guard !simple.isEmpty else { return "<\(q)\(attributes) \(rdf):parseType=\"Resource\"/>" }
                return "<\(q)\(attributes)" + simple.map { newline + i1 + "\($0.0)=\"\(XMLTree.escapeAttribute($0.1))\"" }.joined() + "/>"
            }
            var out = "<\(q)\(attributes)>" + newline + i1 + "<\(rdf):Description"
            out += simple.map { newline + i2 + "\($0.0)=\"\(XMLTree.escapeAttribute($0.1))\"" }.joined() + ">"
            for (fieldName, fieldValue) in complex {
                out += newline + i2 + serialize(qualifiedName: fieldName, fieldValue, indent: i2, scope: scope)
            }
            return out + newline + i1 + "</\(rdf):Description>" + newline + indent + "</\(q)>"
        }
    }

    // MARK: - Layout

    /// Spaces and tabs between the previous newline and `position`; empty when other text precedes it on the line.
    private func indentation(at position: Int) -> String {
        var j = position
        while j > 0, bytes[j - 1] == 0x20 || bytes[j - 1] == 0x09 { j -= 1 }
        guard j == 0 || bytes[j - 1] == 0x0A || bytes[j - 1] == 0x0D else { return "" }
        return string(j..<position)
    }

    private func childIndent(of element: Int) -> String {
        if let first = tree.elements[element].children.first {
            return indentation(at: tree.elements[first].startTag.lowerBound)
        }
        return indentation(at: tree.elements[element].startTag.lowerBound) + " "
    }

    /// Start of the line holding `position` (including its newline), when only indentation precedes it.
    private func lineStart(before position: Int) -> Int {
        var j = position
        while j > 0, bytes[j - 1] == 0x20 || bytes[j - 1] == 0x09 { j -= 1 }
        guard j > 0, bytes[j - 1] == 0x0A else { return j }
        j -= 1
        if j > 0, bytes[j - 1] == 0x0D { j -= 1 }
        return j
    }

    private func trailingWhitespaceStart(of element: XMLElementNode) -> Int {
        guard let end = element.endTag else { return element.startTag.upperBound }
        var j = end.lowerBound
        while j > element.content.lowerBound, XMLTree.isWhitespace(bytes[j - 1]) { j -= 1 }
        return j
    }

    private func string(_ range: Range<Int>) -> String {
        String(decoding: bytes[range], as: UTF8.self)
    }

    private static func contains(_ bytes: [UInt8], _ pattern: String) -> Bool {
        let p = Array(pattern.utf8)
        guard bytes.count >= p.count else { return false }
        for i in 0...(bytes.count - p.count) where bytes[i] == p[0] && Array(bytes[i..<(i + p.count)]) == p { return true }
        return false
    }
}
