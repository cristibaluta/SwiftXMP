# SwiftXMP: implementation plan

A Swift package that reads, edits and creates XMP files for Imagin Raw and Imagin Editor, including Adobe's embedded colour tables. It runs on macOS and iOS with no `#if os(...)`. **This is built first**, before the editor.

## 1. Is there a library already?

None found that covers what we need.

| Option | What it offers | Why not |
|---|---|---|
| [Adobe XMP Toolkit SDK](https://github.com/adobe/XMP-Toolkit-SDK) | Complete XMP, BSD licence, builds for iOS and macOS | C++ to build and bridge; no model of Camera Raw settings |
| Apple ImageIO (`CGImageMetadata`) | Built in on both platforms, reads and writes XMP data | No Camera Raw model; we don't control how it rewrites a file |
| [XMPSidecarKit](https://github.com/rsyncOSX/XMPSidecarKit) | MIT, careful byte-preserving rating edits | Ratings only; macOS 26 only |
| [SwiftMediaMetadata](https://github.com/aagedal/SwiftMediaMetadata) | Broad metadata read and write | GPL-3.0, a problem for a closed or App Store app |
| [spfk-metadata-xmp](https://github.com/ryanfrancesconi/spfk-metadata-xmp) | MIT wrapper around Adobe's toolkit | Aimed at audio and video metadata |

This was a web search, not an exhaustive survey. None of these was built or tested here.

**Decision:** write SwiftXMP, keeping the behaviour of our current code but replacing its parsing with our own parser: no regex and no `XMLDocument`. Saving patches the original bytes (section 3.2).

## 2. What is wrong with moving the code as it is

Found by reading `XmpParser.swift` and `PhotoMetadataService.swift`, and by writing the tests. Each functional problem has a test in `Tests/SwiftXMPTests/RegressionTests.swift` (formerly `KnownIssuesTests.swift`). Since X2 all of them pass; only `hasEdits` is still wrapped in `withKnownIssue` until X4.

| Problem | Effect |
|---|---|
| Uses `XMLDocument` (macOS only); iOS methods are stubs returning `nil` or `""` | Cannot meet the iOS requirement |
| Reads only the first `rdf:Description` | Misses values in files with several blocks |
| Reads attributes only for rating and label | Misses `<xmp:Rating>3</xmp:Rating>` |
| Regex ranges use `String.count`, not UTF-16 length | With emoji in a label, `updateRating` drops the label, rating and `xmp:MetadataDate` |
| Rewrites the description tag and ends it with `>` | A self-closing `<rdf:Description .../>` would become invalid XML |
| Forces `rdf:about=""`, re-sorts attributes, adds `xmlns:rdf` / `xmlns:xmp` to the root | Changes parts of the file nobody edited |
| Label is inserted without XML escaping | A label containing `&` or `"` breaks the file |
| Values are read without XML unescaping | `R&D`, written correctly, reads back as `R&amp;D` |
| `hasEdits` is `contains("crs:")` | A file with only default Camera Raw settings shows as edited |
| Regex patterns compiled on every call; ~200 attributes matched to get one | 354 µs for the rating alone, 525 µs for `parseMetadata` (section 3.2) |

## 3. Design

### 3.1 Platform rules
- Only `Foundation`, `Compression` (zlib) and `CryptoKit` (MD5). All exist on both platforms.
- No AppKit, UIKit, `XMLDocument` or file system access in the core: input and output are `Data`. The apps handle files, sandbox and coordination.
- Minimum OS versions match the app's targets.

### 3.2 Parser and lossless saving
One parser of our own, the same code on macOS and iOS. No regex, no `XMLDocument`. `XMLParser` exists on both platforms but loses attribute order and formatting, so it is used only in tests, as an independent check that our output is well-formed.

**Parse: one pass over the UTF-8 bytes**
- The tokenizer builds an element tree. Each node records the byte ranges of its start tag, each attribute name and value, its text and its end tag, and whether it was self-closing.
- An RDF layer on top collects the properties of every `rdf:Description`, grouped by namespace URI. Prefixes don't matter: `xap:` and `xmp:` with the same URI are the same category. `crs:` and `crd:` are different categories.
- Handles attribute and element forms, several `rdf:Description` blocks, `rdf:Seq` / `Alt` / `Bag`, nested structures, `rdf:parseType="Resource"`, comments, the `xpacket` wrapper, BOM and CRLF. UTF-16 is converted to UTF-8 on read and back on write.
- Entities are decoded on read (`&amp;` → `&`) and values escaped on write.
- Values are kept as text exactly as written (`+0.30`, `False`, `""` versus missing). Conversion to numbers, booleans and dates happens in `XmpMetadata` and `DevelopSettings`.
- DTDs are rejected, input size and nesting depth are capped, and malformed input throws rather than crashing.

**Value model**

| XMP form | Example | `XMPValue` |
|---|---|---|
| Simple, as attribute or element | `xmp:Rating="0"`, `<xmp:Rating>0</xmp:Rating>` | `.text("0")` |
| Ordered list (`rdf:Seq`) | `exif:ISOSpeedRatings`, `dc:creator`, tone curves, `xmpMM:History` | `.seq([...])` |
| Unordered list (`rdf:Bag`) | `dc:subject` | `.bag([...])` |
| Language alternatives (`rdf:Alt`) | `dc:rights`, `crs:Group` | `.alt(["x-default": "..."])` |
| Structure | `exif:Flash`, `crs:Look`, `crs:Parameters`, history events | `.structure([...])` |

Structures stay nested: `crs:Look` → `crs:Parameters` → `crs:Highlights2012` is separate from the top-level `crs:Highlights2012`.

**Save: patch the original**

The document keeps the original bytes and the tree. `serialized()` copies the original and replaces only what changed:

| Edit | What is written |
|---|---|
| None | The original bytes, identical |
| Change a simple value | Only the value bytes, in the form already used (attribute value or element text) |
| Remove a property | The attribute and the whitespace before it, or the whole property element |
| Add a simple value | An attribute after the last attribute of the `rdf:Description` that already uses that namespace (otherwise the first one), with the same indentation; `xmlns:` declaration added if missing |
| Add a list or structure to a self-closing `rdf:Description` | `/>` becomes `>` … `</rdf:Description>` |
| Change a list or structure | That property element only, rewritten with the indentation of its neighbours |
| Any change | `xmp:MetadataDate` set to the save time |

New files (`XMPDocument.empty`) are written from the dictionaries with a fixed layout matching today's template. After that they are edited like any other file.

**Speed** (measured on a real 11.7 KB Camera Raw sidecar with 209 attributes, a Look and a Preset; optimised build, Apple silicon Mac):

| Approach | Per file |
|---|---|
| Current regex, rating only | 354 µs |
| Current regex, `parseMetadata` | 525 µs |
| `XMLParser`, whole file | 507 µs |
| Prototype: one pass over the bytes, every attribute | 70 µs |
| Reading the file, warm cache | 20 µs |

The real parser also builds the tree and decodes entities, so expect around 100–150 µs: still 3–5× faster than today while reading everything. Parsing the whole file is faster than regex for even one value, so there is no separate fast path for the rating.

### 3.3 Package layout

```
SwiftXMP/
  Sources/SwiftXMP/
    XML/        tokenizer, node tree, patching writer
    XMP/        XMPDocument, XMPValue, namespaces, RDF layer, value formatting, dates
    Metadata/   rating, label, creator, rights, EXIF fields
    CameraRaw/  DevelopSettings, defaults, Look, Preset, curves
    Tables/     base85, zlib, RGBTable, .cube conversion
    ACR/        .acr container
  Tests/SwiftXMPTests/
    Fixtures/
```

### 3.4 Public API (sketch)

```swift
public struct XMPNamespace: Hashable, Sendable {
    public let uri: String
    public static let xmp, tiff, exif, exifEX, aux, dc, photoshop, xmpMM, crs, crd: XMPNamespace
}

public struct XMPName: Hashable, Sendable {      // structure fields can mix namespaces
    public let namespace: XMPNamespace
    public let name: String
}

public enum XMPValue: Equatable, Sendable {
    case text(String)                            // exactly as written
    case seq([XMPValue])
    case bag([XMPValue])
    case alt([String: String])                   // language → text
    case structure([XMPName: XMPValue])
}

public struct XMPDocument: Sendable {
    public init(data: Data) throws
    public static func empty(now: Date) -> XMPDocument
    public func serialized(now: Date = Date()) -> Data   // sets xmp:MetadataDate only if something changed

    public func properties(in namespace: XMPNamespace) -> [String: XMPValue]
    public subscript(namespace: XMPNamespace, name: String) -> XMPValue? { get set }  // nil removes

    public var metadata: XmpMetadata { get set } // typed view of the most used entries
    public var develop: DevelopSettings { get set }
    public var look: Look? { get set }
}

public struct XmpMetadata: Equatable, Hashable, Sendable {
    public var label: String?
    public var rating: Int?                      // nil = no xmp:Rating; -1 rejected, 0...5
    public var creator: String?
    public var rights: String?
    public var createDate: String?
    public var modifyDate: String?
    public var cameraModel: String?
    public var lens: String?
    public var focalLength: String?
    public var aperture: String?
    public var shutterSpeed: String?
    public var iso: String?
    public var exposureBias: String?
    public let hasEdits: Bool                    // computed from crs:, ignored on assignment
}
```

Every field of today's `XmpMetadata` is editable except `hasEdits`. A field set to `nil` removes its XMP entry; a field that was `nil` and gets a value adds one. Types stay as today: every field except `rating` and `hasEdits` is a `String`.

Usage:

```swift
var doc = try XMPDocument(data: data)
var meta = doc.metadata
meta.rating = 4
meta.label = "Red"
doc.metadata = meta                     // writes only the fields that differ
let out = doc.serialized()              // the rest of the file is unchanged

let lens = doc[.exifEX, "LensModel"]    // anything without a property
let crs = doc.properties(in: .crs)
```

`XmpMetadata` maps to:

| Property | XMP |
|---|---|
| `rating` | `xmp:Rating`; `nil` when missing or not a number |
| `label` | `xmp:Label` |
| `creator` | First item of `dc:creator` (a list). Setting it replaces only that item; other names are kept. `nil` removes the first item, and the property when no names remain. A new value on a file without `dc:creator` adds a one-item list. All names stay readable through `doc[.dc, "creator"]` |
| `rights` | `dc:rights`, `x-default` |
| `createDate`, `modifyDate` | `xmp:CreateDate`, `xmp:ModifyDate`, as written in the file (time zone offset kept). Convert with `XmpParser.parseDate` when a `Date` is needed |
| `cameraModel` | `tiff:Model` |
| `lens` | `aux:Lens` |
| `focalLength`, `aperture`, `shutterSpeed` | `exif:FocalLength`, `exif:FNumber`, `exif:ExposureTime` |
| `iso` | `exif:ISOSpeedRatings`, first item |
| `exposureBias` | `exif:ExposureBiasValue` |
| `hasEdits` | Until X4: any `crs:` property present (not just the namespace declaration). From X4: replaced by `isDefault(for:)` |

**`XmpParser` stays, as a thin wrapper over `XMPDocument`.** Same static functions and signatures, working on `String`, so existing callers don't change. One implementation for macOS and iOS: the iOS stubs and the `#if os(...)` go away, and `parseDate` becomes available on iOS too.

| Function | Implemented as |
|---|---|
| `parseMetadata(from:)` | `XMPDocument(data:).metadata`; `nil` for empty or unparseable input |
| `extractRating`, `extractLabel` | `parseMetadata(from:)?.rating` / `.label` |
| `updateRating`, `updateLabel` | set the field on `metadata`, then `serialized()`; empty label removes it |
| `replaceLabel(in:newLabel:)` | same as `updateLabel`, except `nil` writes an empty label as today |
| `createXmpContent(rating:label:)` | `XMPDocument.empty(now:)`, then set rating and label |
| `parseDate(_:)` | unchanged logic, moved to shared code |

Differences from today's `XmpParser`, all intended:
- **Missing rating is `nil`**, not `0`. `createXmpContent` and `updateRating` still write `0` when asked to.
- **Edits patch the file** instead of reformatting it (no re-sorted attributes, forced `rdf:about`, or extra namespace declarations).
- **Values are escaped on write and unescaped on read.**
- If the input can't be parsed, `update*` and `replaceLabel` return it unchanged instead of falling back to regex.

```swift
public struct DevelopSettings: Equatable, Codable, Sendable {
    public var exposure: Double?                 // nil = key not present
    public var contrast: Int?
    // ... all supported crs: keys, curves included
}

extension XMPDocument {
    public func nonDefaultSettings(for kind: FileKind) -> [String]
    public func isDefault(for kind: FileKind) -> Bool   // .raw or .rendered
}

public struct RGBTable: Equatable, Sendable {
    public init(divisions: Int, samples: [UInt16], primaries:gamma:gamut:minAmount:maxAmount:) throws
    public static func identity(divisions: Int = 32) throws -> RGBTable
    public subscript(r: Int, g: Int, b: Int) -> (red: UInt16, green: UInt16, blue: UInt16)
    public init(adobeEncoded: String) throws
    public func adobeEncoded() throws -> String
    public var fingerprint: String { get }       // MD5 of the record
    public init(cube: Data, primaries: Primaries, gamma: Gamma, gamut: Gamut = .clip) throws
    public func cubeData(title: String? = nil) -> Data   // input for SwiftCube
}

extension XMPDocument {
    public var rgbTableIDs: [String] { get }
    public func rgbTable(id: String) throws -> RGBTable?
    @discardableResult public mutating func addRGBTable(_: RGBTable) throws -> String  // sets crs:Table_<fingerprint>
}

public struct ACRFile: Sendable {
    public init(data: Data) throws
    public var tables: [String: RGBTable] { get set }
    public func serialized() throws -> Data
}
```

SwiftXMP does not depend on SwiftCube. It produces `.cube` data, and the render package passes it to SwiftCube.

## 4. "Are all values default?"

Defaults are not all zero. Values seen in your untouched settings include sharpening 40, radius +1.0, detail 25, colour noise reduction 25, curve splits 25 / 50 / 75, grading blend 50 and perspective scale 100.

Rules:
1. A missing key counts as default.
2. Compare numbers as numbers (`0`, `+0` and `0.00` are equal).
3. White balance is default when `As Shot` or absent; the stored Kelvin value is then ignored.
4. Curves are default when linear.
5. A look, crop, mask or retouch makes the file non-default.
6. Rating, label and EXIF never count.
7. Defaults differ between RAW and JPEG/TIFF, so the caller passes the file kind.
8. Unrecognised `crs:` settings are reported separately, so the app can show "has settings we don't understand" rather than "unedited".

**Open point:** the default camera profile and lens correction depend on the camera and on the user's Camera Raw preferences. Your sidecar has `crd:CameraProfile="Camera Muted"` but `crs:CameraProfile="Adobe Standard"`. Collect untouched sidecars from several cameras and confirm the defaults table before relying on it. Until then, profile alone does not mark a file as edited.

## 5. Tables

**Decode** (tested in Python on your Polaroid file): base85 text → uncompressed size + zlib stream → binary record. The field layout is in section 5.1 of `Imagin_Editor_Plan.md`.

**Encode** is the reverse (implemented in X5):
- zlib `compress2` at the default level (6) reproduces Adobe's compressed bytes exactly, so a table read from Camera Raw re-encodes byte for byte.
- Store samples as differences from identity. Identity for index i is `(i * 65535 + divisions / 2) / (divisions - 1)`, verified against a real 32-point table. That formula overflows 16 bits for 2 divisions, so the accepted range is 3...64.
- Record tail: primaries, gamma, gamut (UInt32), then min and max amount (Float64; Camera Raw writes 0 and 2). Older records without the tail read with those defaults.
- **Open point:** whether Camera Raw accepts tables larger than 32 divisions. We don't resample.

**Identify tables by the MD5 of their content.** Your preset declares a different ID from its content, and Camera Raw uses the content MD5. Keep the declared ID as an alias so the file still resolves.

**`.cube` output:** red varies fastest, the reverse of Adobe's order.

**`.acr`:** read the layout observed in your file (section 5.0.1 of the editor plan). Writing is experimental until Camera Raw opens our output. When rewriting, keep unknown data; if the layout is not recognised, refuse to write.

## 6. Tests

### 6.1 Fixtures

| Fixture | Source | Checks |
|---|---|---|
| `acr17_look.xmp` | Your `P9061006.xmp` | Look, nested parameters, curves; user sliders at default; file not default because of the look |
| `acr17_look.acr` | Your `P9061006.acr` | One table, ID `35E60E09…` |
| `look_preset.xmp` | Your Polaroid profile | Preset type, group, table, mismatched ID |
| `imagin_rating.xmp` | Current app template | Rating and label; default |
| `acr14_crop_look.xmp` | Your Sony A7 III sidecar, name and document IDs replaced | ~200 attributes, `exif:Flash` structure, `xmpMM:History`, Look with nested parameters, Preset with self-closing parameters, crop; not default. The look only references its table by ID, so it can be committed |
| `acr_untouched.xmp` | To be exported | All default |
| `acr_sliders.xmp` | To be exported, each basic slider at a distinct value | Every value read correctly |
| `acr_crop_mask.xmp` | To be exported | Not default; preserved on edit |
| `elements.xmp` | Hand-written | Element form, other prefixes (`xap:`) |
| `multi_description.xmp` | Hand-written or ExifTool | Several blocks, self-closing tags |
| `crlf_bom_utf16` variants | Hand-written | Encodings and line endings |
| `unicode_escaping.xmp` | Hand-written | `&`, `<`, quotes, emoji, diacritics |
| `lightroom`, `bridge`, `darktable`, `captureone` | To be collected | Real-world variation |
| `broken/*` | Hand-written | Truncated, not XML, DTD, huge, deeply nested, bad table |

**Before committing fixtures:** replace your name and serial numbers in the sidecar. The Polaroid file is copyright Really Nice Images: keep it out of the repository, run its test only when the file is present locally, and use a small table we generate ourselves for the committed tests. The `.acr` contains the same table, so treat it the same way.

### 6.2 Test cases
0. **Current behaviour (done):** `Tests/SwiftXMPTests` covers every `XmpParser` function. Known bugs are wrapped in `withKnownIssue`.
1. **Round trip:** read and serialize every fixture with no edits → identical bytes.
2. **Minimal change:** set rating, label or one slider → only that value and `xmp:MetadataDate` differ.
   - **Properties:** expected dictionary per namespace for each fixture; Look parameters don't mix with top-level `crs:`.
   - **Save cases:** one test per row of the save table in section 3.2, compared byte for byte and checked with `XMLParser`.
3. **Create:** new document → reads back the same values and is well-formed.
4. **Defaults:** expected list of non-default keys for each fixture.
5. **Tables:** decode → encode → decode gives equal samples and ID; identity table; corrupt input throws.
6. **Cube:** asymmetric table confirms channel order; `.cube` → table → `.cube` within 16-bit rounding.
7. **ACR:** read, write, read; unknown layout refuses to write.
8. **Compatibility:** same rating and label results as the current parser on files it handles correctly.
9. **Regressions:** one per row in section 2.
10. **Fuzz:** truncated and altered input never crashes.
11. **Speed:** benchmark on `acr14_crop_look.xmp` against the current `XmpParser`. Reported, not pass/fail. Run with `SWIFTXMP_BENCH=1 swift test -c release --filter Benchmark`. After X2 (M-series, release): tokenize 97 µs, RDF layer 60 µs, parse + `metadata` 172 µs (was 525 µs with regex), parse + edit + save 456 µs. The remaining tokenizer cost is mostly `String` allocation for names and values.

Run `swift test` on macOS and the same suite on an iOS simulator with `xcodebuild test`.

**Manual check:** open files written by SwiftXMP in Camera Raw and confirm rating, label, sliders and look.

## 7. Steps

| # | Step | Done when |
|---|---|---|
| X0 | Create the package, add fixtures, add tests for current behaviour | Done: passes on macOS; compiles for iOS |
| X1 | Parser (tokenizer, tree, RDF layer, `XMPValue` dictionaries) and patching writer | Done: round-trip, properties and save-case tests pass on all fixtures |
| X2 | `XmpMetadata` get and set for every current field; `XmpParser` rewritten as a wrapper over `XMPDocument` | Done: 105 tests pass on macOS, builds for iOS; known issues except `hasEdits` resolved |
| X3 | Imagin Raw uses the package's `XmpParser`; delete the app's copy and the label regex in `PhotoMetadataService` | macOS done: app links local `../SwiftXMP`, copy and regex deleted, builds; rating call sites already treat `nil` as unrated; sidecars are read and written as `Data` through `XMPDocument` (UTF-16 works, no re-parse after save). iOS: app target does not build for reasons unrelated to XMP (`PhotoItem.toDelete` in `IosThumbCell`, main-actor `UIScreen` use in `HDRImageDecoder`) |
| X4 | `DevelopSettings`, curves, Look, Preset, default detection | Default tests pass; edited badge uses `isDefault` |
| X5 | Table decode, encode, `.cube` | Done: `TableTests.swift` passes, including a reference encoding computed independently in Python. The real Camera Raw look in `Tests/SwiftXMPTests/xmps/DSC09536.xmp` (git-ignored: RNI copyright and personal name) decodes, re-encodes byte for byte and converts to `.cube`; those tests skip when the file is absent |
| X6 | `.acr` read, then write | Camera Raw opens our files |
| X7 | README and API docs | Editor work can start |

**Behaviour changes to expect after X3:** files with no rating report `nil` instead of `0`, so the app must treat `nil` as unrated; iOS starts showing sidecar ratings and labels; after X4 untouched Camera Raw files no longer show as edited.

JPEG/TIFF embedded metadata stays in `JpegMetadataWriter` for now; it can pass extracted XMP to SwiftXMP later.

## 8. What I'll need from you when we start

- Sidecars from Camera Raw: one untouched, one with every basic slider moved, one with a crop and a mask. Small files; no RAWs needed.
- Any sidecars from other editors you want to support.
- The app's minimum macOS and iOS versions.

### Decided
- **Editable fields:** every field of today's `XmpMetadata`, except the computed `hasEdits`.
- **Missing rating:** `nil`.
- **`XmpParser`:** kept as a thin wrapper over `XMPDocument` (section 3.4).
- **Creator:** stays a single `String`, the first name in `dc:creator`; editing it leaves the other names alone.
- **Dates:** stay `String`, exactly as written in the file.
