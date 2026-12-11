// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Media timeline filter")
struct NCMediaFilterTests {
    @Test(arguments: [NCMediaFilter.photos, .videos])
    func tappingAFilterSelectsIt(filter: NCMediaFilter) {
        #expect(NCMediaFilter.all.toggled(filter) == filter)
    }

    @Test(arguments: [NCMediaFilter.photos, .videos])
    func tappingTheActiveFilterClearsIt(filter: NCMediaFilter) {
        #expect(filter.toggled(filter) == .all)
    }

    @Test
    func tappingAnotherFilterSwitchesToIt() {
        #expect(NCMediaFilter.photos.toggled(.videos) == .videos)
        #expect(NCMediaFilter.videos.toggled(.photos) == .photos)
    }

    @Test
    func includesMatchesTheKindOfMedia() {
        let image = NKTypeClassFile.image.rawValue
        let video = NKTypeClassFile.video.rawValue
        let document = NKTypeClassFile.document.rawValue

        #expect(NCMediaFilter.all.includes(classFile: image, livePhotoFile: ""))
        #expect(NCMediaFilter.all.includes(classFile: video, livePhotoFile: ""))
        #expect(!NCMediaFilter.all.includes(classFile: document, livePhotoFile: ""))

        #expect(NCMediaFilter.photos.includes(classFile: image, livePhotoFile: ""))
        #expect(!NCMediaFilter.photos.includes(classFile: video, livePhotoFile: ""))

        #expect(NCMediaFilter.videos.includes(classFile: video, livePhotoFile: ""))
        #expect(!NCMediaFilter.videos.includes(classFile: image, livePhotoFile: ""))
    }

    @Test(arguments: [NCMediaFilter.all, .photos, .videos])
    func liveVideoPartIsNeverAVideoOfItsOwn(filter: NCMediaFilter) {
        #expect(!filter.includes(classFile: NKTypeClassFile.video.rawValue, livePhotoFile: "IMG_0001.HEIC"))
    }

    @Test
    func predicateKeepsLiveVideoPartsOnlyWithPhotos() {
        let session = NCSession.Session(account: "user https://cloud.example.com", urlBase: "https://cloud.example.com", user: "user", userId: "user")
        let format: (NCMediaFilter) -> String = {
            NCMedia.getMediaPredicate(session: session, mediaPath: "/Photos", filter: $0).predicateFormat
        }

        #expect(format(.photos).contains("livePhotoFile"))
        #expect(!format(.videos).contains("\"image\""))
        #expect(format(.all).contains("\"image\"") && format(.all).contains("\"video\""))
    }
}
