// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreLocation
import Testing
@testable import Nextcloud

@Suite("Photo map framing")
struct PhotoMapFramingTests {
    private let venice = CLLocationCoordinate2D(latitude: 45.44, longitude: 12.32)
    private let padua = CLLocationCoordinate2D(latitude: 45.41, longitude: 11.88)
    private let vicenza = CLLocationCoordinate2D(latitude: 45.55, longitude: 11.55)
    private let newYork = CLLocationCoordinate2D(latitude: 40.71, longitude: -74.01)
    private let athens = CLLocationCoordinate2D(latitude: 37.98, longitude: 23.73)

    @Test func framesTheAreaWithMostPhotos() {
        let framed = PhotoMapViewController.densestArea(of: [newYork, venice, padua, vicenza, athens, newYork])

        #expect(framed.map(\.latitude) == [venice, padua, vicenza].map(\.latitude))
    }

    @Test func keepsNeighbouringCells() {
        // Vicenza and Padua are in the cell west of Venice's.
        let framed = PhotoMapViewController.densestArea(of: [venice, venice, vicenza, padua])

        #expect(framed.count == 4)
    }

    @Test func prefersTheNewestPhotosOnATie() {
        let framed = PhotoMapViewController.densestArea(of: [athens, newYork])

        #expect(framed.map(\.longitude) == [athens.longitude])
    }

    @Test func returnsNothingForNoPhotos() {
        #expect(PhotoMapViewController.densestArea(of: []).isEmpty)
    }
}
