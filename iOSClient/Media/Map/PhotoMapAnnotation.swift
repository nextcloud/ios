// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import MapKit

/// A geotagged photo or video on the map.
final class PhotoMapAnnotation: NSObject, MKAnnotation {
    let metadata: tableMetadata
    let coordinate: CLLocationCoordinate2D

    init(metadata: tableMetadata) {
        self.metadata = metadata
        self.coordinate = CLLocationCoordinate2D(latitude: metadata.latitude, longitude: metadata.longitude)
    }

    var title: String? {
        metadata.fileNameView
    }
}
