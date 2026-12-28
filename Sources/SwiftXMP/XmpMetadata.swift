//
//  XmpMetadata.swift
//  Imagin Raw
//
//  Created by Cristian Baluta on 26.07.2026.
//

import Foundation

public struct XmpMetadata: Equatable, Hashable, Sendable {
    public var label: String?
    public var rating: Int?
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
    /// True when the file has Camera Raw settings. Read-only: ignored when assigned to `XMPDocument.metadata`.
    public let hasEdits: Bool

    public init(label: String?,
                rating: Int?,
                creator: String?,
                rights: String?,
                createDate: String?,
                modifyDate: String?,
                cameraModel: String?,
                lens: String?,
                focalLength: String?,
                aperture: String?,
                shutterSpeed: String?,
                iso: String?,
                exposureBias: String?,
                hasEdits: Bool) {
        self.label = label
        self.rating = rating
        self.creator = creator
        self.rights = rights
        self.createDate = createDate
        self.modifyDate = modifyDate
        self.cameraModel = cameraModel
        self.lens = lens
        self.focalLength = focalLength
        self.aperture = aperture
        self.shutterSpeed = shutterSpeed
        self.iso = iso
        self.exposureBias = exposureBias
        self.hasEdits = hasEdits
    }
}
