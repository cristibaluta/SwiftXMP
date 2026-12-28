//
//  XmpMetadata.swift
//  Imagin Raw
//
//  Created by Cristian Baluta on 26.07.2026.
//

import Foundation

public struct XmpMetadata: Equatable, Hashable, Sendable {
    public let label: String?
    public let rating: Int?
    public let creator: String?
    public let rights: String?
    public let createDate: String?
    public let modifyDate: String?
    public let cameraModel: String?
    public let lens: String?
    public let focalLength: String?
    public let aperture: String?
    public let shutterSpeed: String?
    public let iso: String?
    public let exposureBias: String?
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
