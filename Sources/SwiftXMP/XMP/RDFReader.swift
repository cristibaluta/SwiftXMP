import Foundation

/// Where a text leaf of a value sits in the source.
enum TextLocation: Sendable {
    case attribute(element: Int, index: Int)
    case elementText(Int)
}

/// Mirrors an `XMPValue`, giving the location of every text leaf.
enum ValueLocation: Sendable {
    case text(TextLocation)
    case array([ValueLocation])
    case alt([String: ValueLocation])
    case structure([XMPName: ValueLocation])
}

/// How a top-level property is written in its `rdf:Description`.
enum PropertyForm: Sendable {
    case attribute(Int)
    case element(Int)
}

struct PropertyEntry: Sendable {
    let description: Int
    let form: PropertyForm
    let value: XMPValue
    let location: ValueLocation
}

/// Top-level XMP properties of a parsed tree.
struct RDFModel: Sendable {
    let rdf: Int
    let descriptions: [Int]
    let entries: [XMPName: PropertyEntry]
    /// Keys in file order.
    let order: [XMPName]
}

/// Reads the RDF/XMP data model from an `XMLTree`.
enum RDFReader {
    private static let rdf = XMPNamespace.rdf.uri

    static func read(_ tree: XMLTree) throws -> RDFModel {
        let elements = tree.elements
        guard let rdfIndex = elements.firstIndex(where: { $0.namespaceURI == rdf && $0.localName == "RDF" }) else {
            throw XMPError.notXMP
        }
        let descriptions = elements[rdfIndex].children.filter { isRDF(elements[$0], "Description") }
        var entries: [XMPName: PropertyEntry] = [:]
        var order: [XMPName] = []
        let capacity = descriptions.reduce(0) { $0 + elements[$1].attributes.count + elements[$1].children.count }
        entries.reserveCapacity(capacity)
        order.reserveCapacity(capacity)

        for d in descriptions {
            let description = elements[d]
            for (i, attribute) in description.attributes.enumerated() where isField(attribute) {
                let key = XMPName(XMPNamespace(attribute.namespaceURI!), attribute.localName)
                guard entries[key] == nil else { continue }
                entries[key] = PropertyEntry(description: d, form: .attribute(i), value: .text(attribute.value),
                                             location: .text(.attribute(element: d, index: i)))
                order.append(key)
            }
            for c in description.children {
                let child = elements[c]
                guard let uri = child.namespaceURI, uri != rdf else { continue }
                let key = XMPName(XMPNamespace(uri), child.localName)
                guard entries[key] == nil else { continue }
                let (value, location) = self.value(of: c, in: tree)
                entries[key] = PropertyEntry(description: d, form: .element(c), value: value, location: location)
                order.append(key)
            }
        }
        return RDFModel(rdf: rdfIndex, descriptions: descriptions, entries: entries, order: order)
    }

    private static func isRDF(_ element: XMLElementNode, _ localName: String) -> Bool {
        element.namespaceURI == rdf && element.localName == localName
    }

    /// An attribute that holds data (not a namespace declaration, `rdf:` syntax or `xml:lang`).
    static func isField(_ attribute: XMLAttributeNode) -> Bool {
        guard !attribute.isNamespaceDeclaration, let uri = attribute.namespaceURI else { return false }
        return uri != rdf && uri != XMLNamespaceURI.xml
    }

    private static func value(of index: Int, in tree: XMLTree) -> (XMPValue, ValueLocation) {
        let element = tree.elements[index]

        if let r = element.attributeIndex(namespace: rdf, localName: "resource") {
            return (.text(element.attributes[r].value), .text(.attribute(element: index, index: r)))
        }
        if let p = element.attributeIndex(namespace: rdf, localName: "parseType"), element.attributes[p].value == "Resource" {
            return structure(of: index, in: tree)
        }
        if element.children.count == 1 {
            let c = element.children[0]
            let child = tree.elements[c]
            if child.namespaceURI == rdf {
                let items = child.children.filter { isRDF(tree.elements[$0], "li") }
                switch child.localName {
                case "Seq", "Bag":
                    let parsed = items.map { value(of: $0, in: tree) }
                    let values = parsed.map(\.0)
                    return (child.localName == "Seq" ? .seq(values) : .bag(values), .array(parsed.map(\.1)))
                case "Alt":
                    var texts: [String: String] = [:]
                    var locations: [String: ValueLocation] = [:]
                    for li in items {
                        let item = tree.elements[li]
                        let lang = item.attributeIndex(namespace: XMLNamespaceURI.xml, localName: "lang")
                            .map { item.attributes[$0].value } ?? "x-default"
                        let (value, location) = value(of: li, in: tree)
                        guard let text = value.text, texts[lang] == nil else { continue }
                        texts[lang] = text
                        locations[lang] = location
                    }
                    return (.alt(texts), .alt(locations))
                case "Description":
                    return structure(of: c, in: tree)
                default:
                    break
                }
            }
        }
        if element.children.isEmpty && !element.attributes.contains(where: isField) {
            return (.text(element.text), .text(.elementText(index)))
        }
        return structure(of: index, in: tree)
    }

    /// Fields from the attributes and child elements of `index`.
    private static func structure(of index: Int, in tree: XMLTree) -> (XMPValue, ValueLocation) {
        let element = tree.elements[index]
        var fields: [XMPName: XMPValue] = [:]
        var locations: [XMPName: ValueLocation] = [:]
        fields.reserveCapacity(element.attributes.count + element.children.count)
        locations.reserveCapacity(element.attributes.count + element.children.count)
        for (i, attribute) in element.attributes.enumerated() where isField(attribute) {
            let key = XMPName(XMPNamespace(attribute.namespaceURI!), attribute.localName)
            guard fields[key] == nil else { continue }
            fields[key] = .text(attribute.value)
            locations[key] = .text(.attribute(element: index, index: i))
        }
        for c in element.children {
            let child = tree.elements[c]
            guard let uri = child.namespaceURI, uri != rdf else { continue }
            let key = XMPName(XMPNamespace(uri), child.localName)
            guard fields[key] == nil else { continue }
            let (value, location) = value(of: c, in: tree)
            fields[key] = value
            locations[key] = location
        }
        return (.structure(fields), .structure(locations))
    }
}
