// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

@MainActor
@Suite("Column levels of the pinch")
struct NCColumnsPinchTransitionTests {
    /// The levels Media passes, see `NCMedia.columnsPinchTransition`.
    private let mediaLevels = [1, 2, 3, 5, 8, 12]

    @Test("Without levels of its own a grid stops at 8 columns")
    func defaultLevels() {
        let transition = NCColumnsPinchTransition()

        #expect(transition.availableLevels(maxColumns: 20) == [1, 2, 3, 5, 8])
    }

    @Test("Media reaches 12 columns when they fit")
    func mediaLevelsOnPhone() {
        let transition = NCColumnsPinchTransition(columnLevels: mediaLevels)

        // A 393 pt wide phone fits 12 cells of 32 pt; wider screens do not get more than the last level.
        #expect(transition.availableLevels(maxColumns: 12) == mediaLevels)
        #expect(transition.availableLevels(maxColumns: 25) == mediaLevels)
    }

    @Test("A narrow grid stops at the columns that fit, between two levels")
    func narrowGrid() {
        let transition = NCColumnsPinchTransition(columnLevels: mediaLevels)

        #expect(transition.availableLevels(maxColumns: 10) == [1, 2, 3, 5, 8, 10])
        #expect(transition.availableLevels(maxColumns: 4) == [1, 2, 3, 4])
    }
}
