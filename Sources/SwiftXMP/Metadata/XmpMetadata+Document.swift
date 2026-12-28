import Foundation

extension XMPDocument {
    /// The most used fields. Setting writes only the fields that differ; `hasEdits` is ignored.
    public var metadata: XmpMetadata {
        get {
            XmpMetadata(
                label: text(.xmp, "Label"),
                rating: text(.xmp, "Rating").flatMap { Int($0.trimmingCharacters(in: .whitespaces)) },
                creator: firstItem(.dc, "creator"),
                rights: rights,
                createDate: text(.xmp, "CreateDate"),
                modifyDate: text(.xmp, "ModifyDate"),
                cameraModel: text(.tiff, "Model"),
                lens: text(.aux, "Lens"),
                focalLength: text(.exif, "FocalLength"),
                aperture: text(.exif, "FNumber"),
                shutterSpeed: text(.exif, "ExposureTime"),
                iso: firstItem(.exif, "ISOSpeedRatings"),
                exposureBias: text(.exif, "ExposureBiasValue"),
                hasEdits: values.keys.contains { $0.namespace == .crs }
            )
        }
        set {
            let old = metadata
            if newValue.label != old.label { setText(.xmp, "Label", newValue.label) }
            if newValue.rating != old.rating { setText(.xmp, "Rating", newValue.rating.map(String.init)) }
            if newValue.creator != old.creator { setFirstItem(.dc, "creator", newValue.creator) }
            if newValue.rights != old.rights { setRights(newValue.rights) }
            if newValue.createDate != old.createDate { setText(.xmp, "CreateDate", newValue.createDate) }
            if newValue.modifyDate != old.modifyDate { setText(.xmp, "ModifyDate", newValue.modifyDate) }
            if newValue.cameraModel != old.cameraModel { setText(.tiff, "Model", newValue.cameraModel) }
            if newValue.lens != old.lens { setText(.aux, "Lens", newValue.lens) }
            if newValue.focalLength != old.focalLength { setText(.exif, "FocalLength", newValue.focalLength) }
            if newValue.aperture != old.aperture { setText(.exif, "FNumber", newValue.aperture) }
            if newValue.shutterSpeed != old.shutterSpeed { setText(.exif, "ExposureTime", newValue.shutterSpeed) }
            if newValue.iso != old.iso { setFirstItem(.exif, "ISOSpeedRatings", newValue.iso) }
            if newValue.exposureBias != old.exposureBias { setText(.exif, "ExposureBiasValue", newValue.exposureBias) }
        }
    }

    // MARK: - Getters

    private func text(_ namespace: XMPNamespace, _ name: String) -> String? {
        self[namespace, name]?.text
    }

    /// First item of a list; also accepts a single text value.
    private func firstItem(_ namespace: XMPNamespace, _ name: String) -> String? {
        switch self[namespace, name] {
        case .text(let s): return s
        case .seq(let items), .bag(let items): return items.first?.text
        case .alt(let texts): return Self.defaultLanguage(in: texts).flatMap { texts[$0] }
        default: return nil
        }
    }

    private var rights: String? {
        switch self[.dc, "rights"] {
        case .text(let s): return s
        case .alt(let texts): return Self.defaultLanguage(in: texts).flatMap { texts[$0] }
        case .seq(let items), .bag(let items): return items.first?.text
        default: return nil
        }
    }

    private static func defaultLanguage(in texts: [String: String]) -> String? {
        texts["x-default"] != nil ? "x-default" : texts.keys.min()
    }

    // MARK: - Setters

    private mutating func setText(_ namespace: XMPNamespace, _ name: String, _ value: String?) {
        self[namespace, name] = value.map(XMPValue.text)
    }

    /// Replaces only the first item, keeping the others. `nil` removes it, and the property once empty.
    private mutating func setFirstItem(_ namespace: XMPNamespace, _ name: String, _ value: String?) {
        switch self[namespace, name] {
        case .text:
            self[namespace, name] = value.map(XMPValue.text)
        case .seq(var items):
            Self.setFirst(&items, value)
            self[namespace, name] = items.isEmpty ? nil : .seq(items)
        case .bag(var items):
            Self.setFirst(&items, value)
            self[namespace, name] = items.isEmpty ? nil : .bag(items)
        default:
            self[namespace, name] = value.map { .seq([.text($0)]) }
        }
    }

    private static func setFirst(_ items: inout [XMPValue], _ value: String?) {
        if let value {
            if items.isEmpty { items = [.text(value)] } else { items[0] = .text(value) }
        } else if !items.isEmpty {
            items.removeFirst()
        }
    }

    /// Replaces the default language, keeping the other languages.
    private mutating func setRights(_ value: String?) {
        switch self[.dc, "rights"] {
        case .text:
            self[.dc, "rights"] = value.map(XMPValue.text)
        case .alt(var texts):
            let language = Self.defaultLanguage(in: texts) ?? "x-default"
            texts[language] = value
            self[.dc, "rights"] = texts.isEmpty ? nil : .alt(texts)
        default:
            self[.dc, "rights"] = value.map { .alt(["x-default": $0]) }
        }
    }
}
