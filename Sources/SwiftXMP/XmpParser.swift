//
//  XmpParser.swift
//  Imagin Raw
//
//  Created by Cristian Baluta on 30.01.2026.
//

import Foundation

/// String-based API kept for compatibility. Uses `XMPDocument`, so edits change only the touched bytes.
public class XmpParser {

    /// Parse XMP content and extract metadata. Nil for empty or unparseable content.
    public static func parseMetadata(from xmpContent: String) -> XmpMetadata? {
        document(xmpContent)?.metadata
    }

    /// The xmp:Rating value; nil when missing or not a number.
    public static func extractRating(from xmpContent: String) -> Int? {
        parseMetadata(from: xmpContent)?.rating
    }

    /// Set the rating. Unparseable content is returned unchanged.
    public static func updateRating(in xmpContent: String, rating: Int) -> String {
        edit(xmpContent) {
            $0.rating = rating
        }
    }

    /// The xmp:Label value.
    public static func extractLabel(from xmpContent: String) -> String? {
        parseMetadata(from: xmpContent)?.label
    }

    /// Set the label; nil or empty removes it. Unparseable content is returned unchanged.
    public static func updateLabel(in xmpContent: String, label: String?) -> String {
        edit(xmpContent) {
            $0.label = (label?.isEmpty ?? true) ? nil : label
        }
    }

    /// Edit the label in place. Nil empties an existing label and does nothing when there is none.
    public static func replaceLabel(in xmpContent: String, newLabel: String?) -> String {
        edit(xmpContent) { metadata in
            if let newLabel {
                metadata.label = newLabel
            } else if metadata.label != nil {
                metadata.label = ""
            }
        }
    }

    /// A new sidecar with the given rating and label.
    public static func createXmpContent(rating: Int = 0, label: String? = nil) -> String {
        let now = Date()
        var document = XMPDocument.empty(now: now)
        document.metadata.rating = rating
        if let label, !label.isEmpty {
            document.metadata.label = label
        }
        return String(decoding: document.serialized(now: now), as: UTF8.self)
    }

    /// Parse an XMP/ISO 8601 date string into a Date.
    /// Handles formats: "YYYY:MM:DD HH:MM:SS", "YYYY-MM-DDTHH:MM:SS", "YYYY-MM-DDTHH:MM:SS+HH:MM"
    public static func parseDate(_ string: String) -> Date? {
        let formatters: [DateFormatter] = [
            {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy:MM:dd HH:mm:ss"
                return f
            }(),
            {
                let f = DateFormatter()
                f.locale = Locale(identifier: "en_US_POSIX")
                f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
                return f
            }(),
        ]
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = iso.date(from: string) {
            return d
        }
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: string) {
            return d
        }
        for f in formatters {
            if let d = f.date(from: string) {
                return d
            }
        }
        return nil
    }

    // MARK: - Private

    private static func document(_ xmpContent: String) -> XMPDocument? {
        guard !xmpContent.isEmpty else {
            return nil
        }
        return try? XMPDocument(data: Data(xmpContent.utf8))
    }

    private static func edit(_ xmpContent: String, _ change: (inout XmpMetadata) -> Void) -> String {
        guard var document = document(xmpContent) else {
            return xmpContent
        }
        change(&document.metadata)

        return String(decoding: document.serialized(), as: UTF8.self)
    }
}
