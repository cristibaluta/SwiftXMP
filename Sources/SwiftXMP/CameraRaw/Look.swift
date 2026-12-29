import Foundation

/// A Camera Raw look (`crs:Look`): settings applied underneath the user's sliders, scaled by `amount`.
/// The table, if any, is referenced by ID; its data is in `crs:Table_<ID>` or in the `.acr` file.
public struct Look: Equatable, Sendable {
    public var name: String?
    public var uuid: String?
    /// `x-default` of `crs:Group`.
    public var group: String?
    /// `crs:Amount`; 1 when absent.
    public var amount: Double
    /// Slider values and curves under `crs:Parameters`.
    public var parameters: DevelopSettings
    /// `crs:RGBTable` under `crs:Parameters`.
    public var rgbTableID: String?
    /// `crs:RGBTableAmount` under `crs:Parameters`; 1 when absent.
    public var rgbTableAmount: Double
    /// Settings under `crs:Parameters` that change the image but aren't modeled (HSL, grading, ...).
    public var unsupportedParameters: [String]

    init?(_ value: XMPValue) {
        guard case .structure(let fields) = value else { return nil }
        func text(_ name: String) -> String? { fields[XMPName(.crs, name)]?.text }
        name = text("Name")
        uuid = text("UUID")
        switch fields[XMPName(.crs, "Group")] {
        case .alt(let texts): group = texts["x-default"] ?? texts.values.first
        case .text(let s): group = s
        default: group = nil
        }
        amount = text("Amount").flatMap(DevelopSettings.number) ?? 1
        var crs: [String: XMPValue] = [:]
        if case .structure(let parameters) = fields[XMPName(.crs, "Parameters")] {
            for (key, value) in parameters where key.namespace == .crs {
                crs[key.name] = value
            }
        }
        parameters = DevelopSettings(crs: crs)
        rgbTableID = crs["RGBTable"]?.text
        rgbTableAmount = crs["RGBTableAmount"]?.text.flatMap(DevelopSettings.number) ?? 1
        unsupportedParameters = DevelopSettings.unsupportedKeys(in: crs)
    }
}

extension XMPDocument {
    /// The look applied to the photo, from `crs:Look`. Change it with `applyLook(_:amount:)`,
    /// `setLookAmount(_:)` or `apply(_:lookPreset:)`.
    public var look: Look? {
        self[.crs, "Look"].flatMap(Look.init)
    }
}
