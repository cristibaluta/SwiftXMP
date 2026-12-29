import Foundation

/// A Camera Raw preset file, as found in `CameraRaw/Settings`.
///
/// Two kinds matter for applying:
/// - `look` presets (profiles in the Profile Browser): their settings and table become the photo's
///   `crs:Look`, scaled by the look amount and kept apart from the user's sliders.
/// - `normal` presets: their settings are copied to the photo. A normal preset can carry a look,
///   usually as a stub (`crs:Stubbed="true"`) that names the look preset by UUID.
public struct Preset: Sendable {
    public enum Kind: Equatable, Sendable {
        case normal
        case look
        case other(String)
    }

    public let kind: Kind
    /// `x-default` of `crs:Name`.
    public let name: String?
    /// `x-default` of `crs:Group`.
    public let group: String?
    public let uuid: String?
    public let cluster: String?
    /// The adjustment keys the preset sets, without preset metadata, the look and tables.
    public let settings: [String: XMPValue]
    /// The look carried by a normal preset.
    public let look: LookReference?
    /// `crs:RGBTable`: the table of a look preset, by the ID the preset declares.
    public let rgbTableID: String?

    /// Identity fields copied to `crs:Look` when the preset is applied as a look.
    let identity: [String: XMPValue]
    /// `crs:Table_<ID>` values, still encoded.
    let tables: [String: XMPValue]

    /// A look as written in a normal preset.
    public struct LookReference: Equatable, Sendable {
        public let name: String?
        public let uuid: String?
        public let amount: Double
        /// Only the name and UUID are in the preset: the settings are in the look preset with that UUID.
        public let isStubbed: Bool
        let value: XMPValue
    }

    public init(data: Data) throws {
        try self.init(document: XMPDocument(data: data))
    }

    public init(document: XMPDocument) throws {
        let crs = document.properties(in: .crs)
        let type = crs["PresetType"]?.text
        guard type != nil || (crs["UUID"] != nil && crs["Name"] != nil) else {
            throw XMPError.notPreset
        }
        switch type {
        case nil, "Normal": kind = .normal
        case "Look": kind = .look
        case let other?: kind = .other(other)
        }
        name = Self.defaultText(crs["Name"])
        group = Self.defaultText(crs["Group"])
        uuid = crs["UUID"]?.text
        cluster = crs["Cluster"]?.text
        rgbTableID = crs["RGBTable"]?.text

        var settings: [String: XMPValue] = [:]
        var identity: [String: XMPValue] = [:]
        var tables: [String: XMPValue] = [:]
        for (key, value) in crs {
            if key.hasPrefix("Table_") {
                tables[String(key.dropFirst(6))] = value
            } else if Self.lookIdentityKeys.contains(key) {
                identity[key] = value
            } else if !Self.metadataKeys.contains(key) {
                settings[key] = value
            }
        }
        self.settings = settings
        self.identity = identity
        self.tables = tables

        if let value = crs["Look"], case .structure(let fields) = value {
            look = LookReference(
                name: Self.defaultText(fields[XMPName(.crs, "Name")]),
                uuid: fields[XMPName(.crs, "UUID")]?.text,
                amount: fields[XMPName(.crs, "Amount")]?.text.flatMap(DevelopSettings.number) ?? 1,
                isStubbed: fields[XMPName(.crs, "Stubbed")]?.text?.lowercased() == "true",
                value: value
            )
        } else {
            look = nil
        }
    }

    /// The table of a look preset; nil when it has none.
    public func rgbTable() throws -> RGBTable? {
        guard let id = rgbTableID else { return nil }
        return try table(id: id)
    }

    func table(id: String) throws -> RGBTable? {
        guard let value = tables[id] else { return nil }
        guard let text = value.text else {
            throw XMPError.invalidTable(reason: "crs:Table_\(id) is not text")
        }
        return try RGBTable(adobeEncoded: text)
    }

    /// Name, group and so on: copied to the top of `crs:Look` when applied as a look.
    static let lookIdentityKeys: Set<String> = [
        "Name", "Group", "Cluster", "UUID", "Copyright", "ContactInfo"
    ]

    /// Keys that describe the preset, not the photo.
    static let metadataKeys: Set<String> = [
        "PresetType", "ShortName", "SortName", "Description", "SupportsAmount", "SupportsColor",
        "SupportsMonochrome", "SupportsHighDynamicRange", "SupportsNormalDynamicRange",
        "SupportsSceneReferred", "SupportsOutputReferred", "CameraModelRestriction",
        "HasSettings", "Look", "Preset", "Amount", "RGBTable"
    ]

    /// Settings that belong in a look's parameters but not at the top level of a photo.
    static let lookOnlyKeys: Set<String> = ["Version", "RGBTableAmount"]

    static func defaultText(_ value: XMPValue?) -> String? {
        switch value {
        case .alt(let texts): texts["x-default"] ?? texts.values.first
        case .text(let text): text
        default: nil
        }
    }

    /// `1`, `0.5`: the shortest form, like Camera Raw writes `crs:Amount`.
    static func formatAmount(_ amount: Double) -> String {
        let rounded = (amount * 1_000_000).rounded() / 1_000_000
        if rounded == rounded.rounded() { return String(Int(rounded)) }
        var text = String(format: "%.6f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }
}

extension XMPDocument {
    /// Sets `crs:Look` from a look preset, the way Camera Raw does: the preset's name, group and UUID
    /// on top, its settings under `crs:Parameters`. The table is stored as `crs:Table_<fingerprint>`,
    /// and `crs:Parameters/crs:RGBTable` names it by fingerprint. `nil` removes the look.
    /// A table of the previous look stored in this document is removed when no longer referenced.
    public mutating func applyLook(_ preset: Preset?, amount: Double = 1) throws {
        let oldTableID = look?.rgbTableID
        var newTableID: String?
        if let preset {
            var parameters: [XMPName: XMPValue] = [:]
            for (key, value) in preset.settings {
                parameters[XMPName(.crs, key)] = value
            }
            if let table = try preset.rgbTable() {
                newTableID = try addRGBTable(table)
                parameters[XMPName(.crs, "RGBTable")] = .text(newTableID!)
            }
            var fields: [XMPName: XMPValue] = [:]
            for (key, value) in preset.identity {
                // Camera Raw writes the look's name as plain text, the group as an alternative.
                fields[XMPName(.crs, key)] = key == "Name" ? Preset.defaultText(value).map(XMPValue.text) : value
            }
            fields[XMPName(.crs, "Amount")] = .text(Preset.formatAmount(amount))
            fields[XMPName(.crs, "Parameters")] = .structure(parameters)
            self[.crs, "Look"] = .structure(fields)
            markHasSettings()
        } else {
            self[.crs, "Look"] = nil
        }
        if let oldTableID, oldTableID != newTableID, self[.crs, "RGBTable"]?.text != oldTableID {
            self[.crs, "Table_\(oldTableID)"] = nil
        }
    }

    /// Changes `crs:Amount` of the current look. Does nothing without a look.
    public mutating func setLookAmount(_ amount: Double) {
        guard case .structure(var fields) = self[.crs, "Look"] else { return }
        fields[XMPName(.crs, "Amount")] = .text(Preset.formatAmount(amount))
        self[.crs, "Look"] = .structure(fields)
    }

    /// Applies a preset like Camera Raw: a look preset becomes the look; a normal preset's settings
    /// replace the photo's, and its look, if any, replaces the photo's look. Settings the preset
    /// doesn't include stay as they are.
    ///
    /// A stubbed look is resolved with `lookPreset(uuid)`. Returns the look that couldn't be resolved,
    /// if any; the rest of the preset is applied anyway.
    @discardableResult
    public mutating func apply(
        _ preset: Preset,
        lookPreset: (String) -> Preset? = { _ in nil }
    ) throws -> Preset.LookReference? {
        switch preset.kind {
        case .look:
            try applyLook(preset)
            return nil
        case .normal, .other:
            break
        }
        for (key, value) in preset.settings where !Preset.lookOnlyKeys.contains(key) {
            let current = self[.crs, key]
            if let a = current?.text.flatMap(DevelopSettings.number),
               let b = value.text.flatMap(DevelopSettings.number), a == b {
                continue
            }
            if current != value { self[.crs, key] = value }
        }
        markHasSettings()

        guard let reference = preset.look else { return nil }
        if reference.isStubbed {
            guard let uuid = reference.uuid, let resolved = lookPreset(uuid) else { return reference }
            try applyLook(resolved, amount: reference.amount)
            return nil
        }
        // A full look: copy it, with its table if the preset has it.
        let oldTableID = look?.rgbTableID
        var value = reference.value
        if case .structure(var fields) = value,
           case .structure(var parameters) = fields[XMPName(.crs, "Parameters")],
           let id = parameters[XMPName(.crs, "RGBTable")]?.text,
           let table = try preset.table(id: id) {
            let fingerprint = try addRGBTable(table)
            parameters[XMPName(.crs, "RGBTable")] = .text(fingerprint)
            fields[XMPName(.crs, "Parameters")] = .structure(parameters)
            value = .structure(fields)
        }
        self[.crs, "Look"] = value
        if let oldTableID, oldTableID != look?.rgbTableID, self[.crs, "RGBTable"]?.text != oldTableID {
            self[.crs, "Table_\(oldTableID)"] = nil
        }
        return nil
    }

    private mutating func markHasSettings() {
        if self[.crs, "HasSettings"]?.text != "True" {
            self[.crs, "HasSettings"] = .text("True")
        }
        if self[.crs, "ProcessVersion"] == nil {
            self[.crs, "ProcessVersion"] = .text(DevelopSettings.currentProcessVersion)
        }
    }
}
