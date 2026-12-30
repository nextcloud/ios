// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Auto Upload library progress")
@MainActor
struct NCAutoUploadCounterTests {
    @Test("A known total gives a share and a percentage that is rounded down")
    func wholeLibraryProgress() throws {
        let counter = NCAutoUploadCounter(previewCount: 1, previewRemainingAssets: 1, previewTotalAssets: 1000)
        #expect(try #require(counter.assetProgress) == 0.999)
        // 99.9% must not read as 100% while one photo is still waiting.
        #expect(counter.assetProgressPercentage?.contains("99") == true)
        #expect(counter.assetProgressMessage?.contains("999") == true)
    }

    @Test("Without a total only the photos and videos left are reported")
    func fromDateProgress() {
        let counter = NCAutoUploadCounter(previewCount: 37, previewRemainingAssets: 37)
        #expect(counter.assetProgress == nil)
        #expect(counter.assetProgressPercentage == nil)
        #expect(counter.assetProgressMessage?.contains("37") == true)
    }

    @Test("The app's own queue is the live figure while the progress date waits for the next scan")
    func queueLeadsProgress() throws {
        let counter = NCAutoUploadCounter(previewCount: 250, previewRemainingAssets: 1000, previewTotalAssets: 1000)
        #expect(try #require(counter.assetProgress) == 0.75)
    }

    @Test("Nothing is shown once every photo and video is uploaded or before the first count")
    func hiddenWhenComplete() {
        for counter in [NCAutoUploadCounter(previewCount: 0, previewRemainingAssets: 0, previewTotalAssets: 1000),
                        NCAutoUploadCounter(previewCount: 0, previewRemainingAssets: 500, previewTotalAssets: 1000),
                        NCAutoUploadCounter()] {
            #expect(counter.assetProgress == nil)
            #expect(counter.assetProgressMessage == nil)
        }
    }
}
