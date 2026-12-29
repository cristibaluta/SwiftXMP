import Foundation

/// A point of a Camera Raw point curve; both axes are 0...255.
public struct CurvePoint: Equatable, Hashable, Codable, Sendable {
    public var x: Int
    public var y: Int

    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }
}

/// A Camera Raw point curve (`crs:ToneCurvePV2012*`), stored as an `rdf:Seq` of `"x, y"`.
public struct ToneCurve: Equatable, Hashable, Codable, Sendable {
    public var points: [CurvePoint]

    public init(points: [CurvePoint]) {
        self.points = points
    }

    public static let linear = ToneCurve(points: [CurvePoint(0, 0), CurvePoint(255, 255)])

    public var isLinear: Bool {
        points.allSatisfy { $0.x == $0.y }
    }

    init?(_ value: XMPValue) {
        guard let items = value.items else { return nil }
        var points: [CurvePoint] = []
        for item in items {
            guard let parts = item.text?.split(separator: ","), parts.count == 2,
                  let x = DevelopSettings.number(parts[0]), let y = DevelopSettings.number(parts[1]) else {
                return nil
            }
            points.append(CurvePoint(Int(x.rounded()), Int(y.rounded())))
        }
        self.points = points
    }

    var xmpValue: XMPValue {
        .seq(points.map { .text("\($0.x), \($0.y)") })
    }
}

/// The Camera Raw develop settings the editor reads and writes. `nil` means the key is absent,
/// which Camera Raw treats as its default. Everything else (Texture, Clarity, Dehaze, HSL, …) is
/// reported by `unsupportedKeys(in:)`.
///
/// Works on top-level `crs:` properties and on the `crs:Parameters` of a look.
public struct DevelopSettings: Equatable, Hashable, Codable, Sendable {
    public var processVersion: String?
    /// `As Shot`, `Auto`, `Custom` or a preset name such as `Daylight`.
    public var whiteBalance: String?
    /// Kelvin, 2000...50000. Ignored by Camera Raw when `whiteBalance` is `As Shot`.
    public var temperature: Int?
    /// -150...150.
    public var tint: Int?
    /// EV, -5...5 (`crs:Exposure2012`).
    public var exposure: Double?
    /// -100...100 (`crs:*2012`).
    public var contrast: Int?
    public var highlights: Int?
    public var shadows: Int?
    public var whites: Int?
    public var blacks: Int?
    /// -100...100.
    public var vibrance: Int?
    public var saturation: Int?

    /// Parametric curve, -100...100 per region.
    public var parametricShadows: Int?
    public var parametricDarks: Int?
    public var parametricLights: Int?
    public var parametricHighlights: Int?
    /// Region boundaries, 0...100. Defaults 25, 50, 75.
    public var parametricShadowSplit: Int?
    public var parametricMidtoneSplit: Int?
    public var parametricHighlightSplit: Int?

    /// Point curves (`crs:ToneCurvePV2012`, `…Red`, `…Green`, `…Blue`).
    public var toneCurve: ToneCurve?
    public var toneCurveRed: ToneCurve?
    public var toneCurveGreen: ToneCurve?
    public var toneCurveBlue: ToneCurve?

    public init() {}

    /// Current Camera Raw process version, written when a file has none.
    public static let currentProcessVersion = "15.4"

    // MARK: - Keys

    nonisolated(unsafe) private static let textKeys: [(String, WritableKeyPath<DevelopSettings, String?>)] = [
        ("ProcessVersion", \.processVersion),
        ("WhiteBalance", \.whiteBalance)
    ]

    /// Integers, and whether Camera Raw writes a sign (`+25`).
    nonisolated(unsafe) private static let intKeys: [(String, WritableKeyPath<DevelopSettings, Int?>, Bool)] = [
        ("Temperature", \.temperature, false),
        ("Tint", \.tint, true),
        ("Contrast2012", \.contrast, true),
        ("Highlights2012", \.highlights, true),
        ("Shadows2012", \.shadows, true),
        ("Whites2012", \.whites, true),
        ("Blacks2012", \.blacks, true),
        ("Vibrance", \.vibrance, true),
        ("Saturation", \.saturation, true),
        ("ParametricShadows", \.parametricShadows, true),
        ("ParametricDarks", \.parametricDarks, true),
        ("ParametricLights", \.parametricLights, true),
        ("ParametricHighlights", \.parametricHighlights, true),
        ("ParametricShadowSplit", \.parametricShadowSplit, false),
        ("ParametricMidtoneSplit", \.parametricMidtoneSplit, false),
        ("ParametricHighlightSplit", \.parametricHighlightSplit, false)
    ]

    nonisolated(unsafe) private static let curveKeys: [(String, WritableKeyPath<DevelopSettings, ToneCurve?>)] = [
        ("ToneCurvePV2012", \.toneCurve),
        ("ToneCurvePV2012Red", \.toneCurveRed),
        ("ToneCurvePV2012Green", \.toneCurveGreen),
        ("ToneCurvePV2012Blue", \.toneCurveBlue)
    ]

    private static let exposureKey = "Exposure2012"

    /// Every `crs:` key this struct models.
    public static let modeledKeys: Set<String> = Set(
        textKeys.map(\.0) + intKeys.map(\.0) + curveKeys.map(\.0) + [exposureKey]
    )

    // MARK: - Reading

    /// Reads from `crs:` properties keyed by local name. Values that can't be parsed count as absent.
    public init(crs fields: [String: XMPValue]) {
        for (key, path) in Self.textKeys {
            self[keyPath: path] = fields[key]?.text
        }
        for (key, path, _) in Self.intKeys {
            self[keyPath: path] = fields[key]?.text.flatMap(Self.number).map { Int($0.rounded()) }
        }
        exposure = fields[Self.exposureKey]?.text.flatMap(Self.number)
        for (key, path) in Self.curveKeys {
            self[keyPath: path] = fields[key].flatMap(ToneCurve.init)
        }
    }

    /// Reads from the fields of a structure such as `crs:Parameters`.
    init(structure fields: [XMPName: XMPValue]) {
        var crs: [String: XMPValue] = [:]
        for (key, value) in fields where key.namespace == .crs {
            crs[key.name] = value
        }
        self.init(crs: crs)
    }

    // MARK: - Writing

    /// The value for each modeled key, `nil` for absent keys. Numbers use Camera Raw's formatting.
    func xmpValues() -> [String: XMPValue?] {
        // updateValue keeps nil entries; assigning nil through the subscript would drop the key.
        var out: [String: XMPValue?] = [:]
        for (key, path) in Self.textKeys {
            out.updateValue(self[keyPath: path].map(XMPValue.text), forKey: key)
        }
        for (key, path, signed) in Self.intKeys {
            out.updateValue(self[keyPath: path].map { .text(Self.format($0, signed: signed)) }, forKey: key)
        }
        out.updateValue(exposure.map { .text(Self.formatExposure($0)) }, forKey: Self.exposureKey)
        for (key, path) in Self.curveKeys {
            out.updateValue(self[keyPath: path].map(\.xmpValue), forKey: key)
        }
        return out
    }

    static func format(_ value: Int, signed: Bool) -> String {
        signed && value > 0 ? "+\(value)" : "\(value)"
    }

    /// `0.00`, `+0.30`, `-1.25`.
    static func formatExposure(_ value: Double) -> String {
        let hundredths = Int((value * 100).rounded())
        guard hundredths != 0 else { return "0.00" }
        let sign = hundredths > 0 ? "+" : "-"
        let magnitude = abs(hundredths)
        let fraction = magnitude % 100
        return "\(sign)\(magnitude / 100).\(fraction < 10 ? "0" : "")\(fraction)"
    }

    /// Accepts `+25`, `-0.30`, ` 25 `.
    static func number<S: StringProtocol>(_ text: S) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let unsigned = trimmed.hasPrefix("+") ? String(trimmed.dropFirst()) : trimmed
        guard let value = Double(unsigned), value.isFinite else { return nil }
        return value
    }

    // MARK: - Unsupported settings

    /// Keys that describe the file or the settings themselves, never an adjustment.
    private static let informationalKeys: Set<String> = [
        "Version", "ProcessVersion", "HasSettings", "HasCrop", "AlreadyApplied", "RawFileName",
        "CameraProfile", "CameraProfileDigest", "ToneCurveName2012", "ToneCurveName",
        "LensProfileSetup", "LensProfileName", "LensProfileFilename", "LensProfileDigest",
        "LensProfileIsEmbedded", "LensProfileDistortionScale", "LensProfileVignettingScale",
        "LensProfileChromaticAberrationScale", "AutoWhiteVersion", "GrainSeed", "UprightVersion",
        "UprightCenterMode", "UprightCenterNormX", "UprightCenterNormY", "UprightFocalMode",
        "UprightFocalLength35mm", "UprightPreview", "UprightTransformCount", "UprightFourSegmentsCount",
        "UprightDependentDigest", "UprightGuidedDependentDigest", "Look", "Preset",
        "RGBTable", "RGBTableAmount", "LookTable", "SupportsAmount", "SupportsMonochrome",
        "SupportsHighDynamicRange", "SupportsNormalDynamicRange", "SupportsSceneReferred",
        "SupportsOutputReferred", "CameraModelRestriction", "Copyright", "ContactInfo"
    ]

    /// Defaults that are not zero.
    private static let nonZeroDefaults: [String: Double] = [
        "Sharpness": 40, "SharpenRadius": 1, "SharpenDetail": 25, "ColorNoiseReduction": 25,
        "ColorNoiseReductionDetail": 50, "ColorNoiseReductionSmoothness": 50,
        "LuminanceNoiseReductionDetail": 50, "ColorGradeBlending": 50, "GrainSize": 25,
        "GrainFrequency": 50, "PerspectiveScale": 100, "PostCropVignetteMidpoint": 50,
        "PostCropVignetteFeather": 50, "VignetteMidpoint": 50, "CropRight": 1, "CropBottom": 1,
        "DefringePurpleHueLo": 30, "DefringePurpleHueHi": 70, "DefringeGreenHueLo": 40, "DefringeGreenHueHi": 60
    ]

    /// `crs:` keys that change the image but that this struct doesn't model, sorted.
    /// Zero values, `False`, linear curves and known defaults are not reported. Approximate until
    /// the defaults are confirmed against untouched Camera Raw files (SwiftXMP plan, section 4).
    public static func unsupportedKeys(in fields: [String: XMPValue]) -> [String] {
        var out: [String] = []
        for (key, value) in fields {
            guard !modeledKeys.contains(key), !informationalKeys.contains(key), !key.hasPrefix("Table_") else {
                continue
            }
            switch value {
            case .text(let text):
                if text.isEmpty || text == "False" { continue }
                if let number = number(text), number == (nonZeroDefaults[key] ?? 0) { continue }
            case .seq(let items), .bag(let items):
                if items.isEmpty { continue }
                if key.hasPrefix("ToneCurve"), let curve = ToneCurve(value), curve.isLinear { continue }
            default:
                break
            }
            out.append(key)
        }
        return out.sorted()
    }
}

extension XMPDocument {
    /// Top-level develop settings. Setting writes only keys whose value changed (compared as numbers,
    /// so `+0.30` and `0.3` are equal), sets `crs:HasSettings`, and adds `crs:ProcessVersion` if missing.
    /// Every other `crs:` property, including looks, masks and crop, is left untouched.
    public var develop: DevelopSettings {
        get { DevelopSettings(crs: properties(in: .crs)) }
        set {
            let old = develop
            guard newValue != old else { return }
            let oldValues = old.xmpValues()
            for (key, value) in newValue.xmpValues() where value != oldValues[key] ?? nil {
                self[.crs, key] = value
            }
            if self[.crs, "HasSettings"]?.text != "True" {
                self[.crs, "HasSettings"] = .text("True")
            }
            if self[.crs, "ProcessVersion"] == nil {
                self[.crs, "ProcessVersion"] = .text(DevelopSettings.currentProcessVersion)
            }
        }
    }

    /// Top-level `crs:` settings that change the image but aren't in `DevelopSettings`.
    public var unsupportedDevelopKeys: [String] {
        DevelopSettings.unsupportedKeys(in: properties(in: .crs))
    }
}
