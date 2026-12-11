// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit

/// The kind of media the Media timeline shows.
///
/// The filter is picked from the palette in the Media options menu, which has no "All"
/// item: tapping the active filter again clears it.
enum NCMediaFilter: Sendable, Equatable {
    case all
    case photos
    case videos
    case favorites

    /// Returns the filter that is active after the user taps `filter` in the palette.
    func toggled(_ filter: NCMediaFilter) -> NCMediaFilter {
        self == filter ? .all : filter
    }

    /// Whether a file found on the server belongs in the timeline with this filter.
    /// The video part of a Live Photo is never counted as a video of its own.
    func includes(classFile: String, livePhotoFile: String, favorite: Bool) -> Bool {
        let isImage = classFile == NKTypeClassFile.image.rawValue
        let isVideo = classFile == NKTypeClassFile.video.rawValue && livePhotoFile.isEmpty
        switch self {
        case .all:
            return isImage || isVideo
        case .photos:
            return isImage
        case .videos:
            return isVideo
        case .favorites:
            return favorite && (isImage || isVideo)
        }
    }
}
