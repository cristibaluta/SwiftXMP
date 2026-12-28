import Foundation
@testable import SwiftXMP

/// Hand-written XMP samples. No personal names or serial numbers.
enum Fixtures {

    /// A Camera Raw style sidecar: attribute form, nested creator/rights/ISO, develop settings.
    static let cameraRaw = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:tiff="http://ns.adobe.com/tiff/1.0/"
            xmlns:exif="http://ns.adobe.com/exif/1.0/"
            xmlns:aux="http://ns.adobe.com/exif/1.0/aux/"
            xmlns:dc="http://purl.org/dc/elements/1.1/"
            xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
           xmp:Rating="4"
           xmp:Label="Red"
           xmp:CreateDate="2024-09-06T10:15:30.12+03:00"
           xmp:ModifyDate="2024-09-07T11:00:00+03:00"
           xmp:MetadataDate="2024-09-07T11:00:00+03:00"
           tiff:Model="E-M1MarkIII"
           aux:Lens="OLYMPUS M.12-40mm F2.8"
           exif:FocalLength="25/1"
           exif:FNumber="28/10"
           exif:ExposureTime="1/250"
           exif:ExposureBiasValue="-7/10"
           crs:Version="17.0"
           crs:Exposure2012="+0.50">
           <exif:ISOSpeedRatings>
            <rdf:Seq>
             <rdf:li>200</rdf:li>
            </rdf:Seq>
           </exif:ISOSpeedRatings>
           <dc:creator>
            <rdf:Seq>
             <rdf:li>Jane Doe</rdf:li>
             <rdf:li>John Roe</rdf:li>
            </rdf:Seq>
           </dc:creator>
           <dc:rights>
            <rdf:Alt>
             <rdf:li xml:lang="x-default">© 2024 Jane Doe</rdf:li>
            </rdf:Alt>
           </dc:rights>
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """

    /// What Imagin Raw writes today: rating and label, no develop settings.
    static let imagin = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="Adobe XMP Core 7.0-c000 1.000000, 0000/00/00-00:00:00">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:dc="http://purl.org/dc/elements/1.1/"
           xmp:Rating="3"
           xmp:CreatorTool=""
           xmp:ModifyDate="2020-01-01T10:00:00+03:00"
           xmp:CreateDate="2020-01-01T10:00:00+03:00"
           xmp:MetadataDate="2020-01-01T10:00:00+03:00"
           xmp:Label="Green">
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """

    /// No rating, no label, no MetadataDate.
    static let bare = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
           xmp:CreatorTool="Test">
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """

    /// Creator and rights given as attributes instead of nested arrays.
    static let attributeCreator = """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
            xmlns:dc="http://purl.org/dc/elements/1.1/"
           xmp:Rating="1"
           dc:creator="Studio"
           dc:rights="All rights reserved">
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """

    /// Builds a minimal sidecar with the given attributes on a single rdf:Description.
    static func sidecar(_ attributes: String, body: String = "") -> String {
        """
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
         <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
          <rdf:Description rdf:about=""
            xmlns:xmp="http://ns.adobe.com/xap/1.0/"
           \(attributes)>\(body)
          </rdf:Description>
         </rdf:RDF>
        </x:xmpmeta>
        """
    }
}

// MARK: - Helpers

/// Independent well-formedness check using Foundation's XMLParser (available on macOS and iOS).
func isWellFormedXML(_ string: String) -> Bool {
    XMLParser(data: Data(string.utf8)).parse()
}

/// Raw text of the first `name="..."` attribute anywhere in the string.
func attributeValue(_ name: String, in string: String) -> String? {
    let pattern = NSRegularExpression.escapedPattern(for: name) + #"\s*=\s*"([^"]*)""#
    guard let regex = try? NSRegularExpression(pattern: pattern),
          let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)),
          let range = Range(match.range(at: 1), in: string) else {
        return nil
    }
    return String(string[range])
}

/// Number of times `name=` appears as an attribute.
func attributeCount(_ name: String, in string: String) -> Int {
    let pattern = NSRegularExpression.escapedPattern(for: name) + #"\s*="#
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
    return regex.numberOfMatches(in: string, range: NSRange(string.startIndex..., in: string))
}

/// Replaces the value of xmp:MetadataDate so outputs written at different times can be compared.
func normalizingMetadataDate(_ string: String) -> String {
    string.replacingOccurrences(of: #"xmp:MetadataDate="[^"]*""#,
                                with: #"xmp:MetadataDate="""#,
                                options: .regularExpression)
}

/// True when `value` is an ISO 8601 date with time zone within `tolerance` seconds of now.
func isRecentISODate(_ value: String?, tolerance: TimeInterval = 120) -> Bool {
    guard let value else { return false }
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withInternetDateTime]
    guard let date = formatter.date(from: value) else { return false }
    return abs(date.timeIntervalSinceNow) < tolerance
}

extension XmpMetadata {
    /// Copy with rating and label cleared, to check that an edit left everything else alone.
    func ignoringRatingAndLabel() -> XmpMetadata {
        XmpMetadata(label: nil, rating: nil, creator: creator, rights: rights,
                    createDate: createDate, modifyDate: modifyDate, cameraModel: cameraModel,
                    lens: lens, focalLength: focalLength, aperture: aperture,
                    shutterSpeed: shutterSpeed, iso: iso, exposureBias: exposureBias,
                    hasEdits: hasEdits)
    }
}
