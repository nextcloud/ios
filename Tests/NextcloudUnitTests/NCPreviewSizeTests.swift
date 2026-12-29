// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Preview sizes")
struct NCPreviewSizeTests {
    private let global = NCGlobal.shared

    @Test("A grid picks the smallest preview that still fills its cells", arguments: [
        // Columns, view width in points, expected size.
        (1, 393.0, ".1024.preview.jpg"),
        (3, 393.0, ".512.preview.jpg"),
        (5, 393.0, ".256.preview.jpg"),
        (8, 393.0, ".128.preview.jpg"),
        // A wider phone has wider cells at 8 columns: the 128 px preview would look soft.
        (8, 440.0, ".256.preview.jpg"),
        // The densest level of Media.
        (12, 393.0, ".128.preview.jpg"),
        (12, 440.0, ".128.preview.jpg"),
        (20, 393.0, ".64.preview.jpg")
    ])
    func sizeForColumns(column: Int, viewWidth: Double, expected: String) {
        #expect(global.getSizeExtension(column: column, viewWidth: viewWidth) == expected)
    }

    @Test("A width between two whole numbers does not fall through to the biggest size")
    func fractionalWidths() {
        // Cell width times 4 is 84.5, 200.5 and 384.5: each sits between two sizes.
        #expect(global.getSizeExtension(column: 1, viewWidth: 21.125) == global.previewExt64)
        #expect(global.getSizeExtension(column: 1, viewWidth: 50.125) == global.previewExt128)
        #expect(global.getSizeExtension(column: 1, viewWidth: 96.125) == global.previewExt256)
    }

    @Test("A grid that does not know its columns yet asks for the 256 px preview")
    func unknownColumns() {
        #expect(global.getSizeExtension(column: 0, viewWidth: 393) == global.previewExt256)
    }

    @Test("Every size is listed once, and the small ones are part of the list")
    func listOfSizes() {
        #expect(Set(global.previewExtAll).count == global.previewExtAll.count)
        #expect(global.previewExtAll.first == global.previewExt64)
        #expect(global.previewExtAll.last == global.previewExt1024)

        for small in global.previewSmallSizes {
            #expect(global.previewExtAll.contains(small.ext))
        }
    }
}
