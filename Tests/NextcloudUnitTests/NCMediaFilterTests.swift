// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Media timeline filter")
struct NCMediaFilterTests {
    @Test(arguments: [NCMediaFilter.photos, .videos, .favorites])
    func tappingAFilterSelectsIt(filter: NCMediaFilter) {
        #expect(NCMediaFilter.all.toggled(filter) == filter)
    }

    @Test(arguments: [NCMediaFilter.photos, .videos, .favorites])
    func tappingTheActiveFilterClearsIt(filter: NCMediaFilter) {
        #expect(filter.toggled(filter) == .all)
    }

    @Test
    func tappingAnotherFilterSwitchesToIt() {
        #expect(NCMediaFilter.photos.toggled(.videos) == .videos)
        #expect(NCMediaFilter.videos.toggled(.photos) == .photos)
        #expect(NCMediaFilter.photos.toggled(.favorites) == .favorites)
    }

    @Test
    func includesMatchesTheKindOfMedia() {
        let image = NKTypeClassFile.image.rawValue
        let video = NKTypeClassFile.video.rawValue
        let document = NKTypeClassFile.document.rawValue

        #expect(NCMediaFilter.all.includes(classFile: image, livePhotoFile: "", favorite: false))
        #expect(NCMediaFilter.all.includes(classFile: video, livePhotoFile: "", favorite: false))
        #expect(!NCMediaFilter.all.includes(classFile: document, livePhotoFile: "", favorite: false))

        #expect(NCMediaFilter.photos.includes(classFile: image, livePhotoFile: "", favorite: false))
        #expect(!NCMediaFilter.photos.includes(classFile: video, livePhotoFile: "", favorite: false))

        #expect(NCMediaFilter.videos.includes(classFile: video, livePhotoFile: "", favorite: false))
        #expect(!NCMediaFilter.videos.includes(classFile: image, livePhotoFile: "", favorite: false))
    }

    @Test
    func favoritesKeepOnlyFavoriteMedia() {
        let image = NKTypeClassFile.image.rawValue
        let video = NKTypeClassFile.video.rawValue
        let document = NKTypeClassFile.document.rawValue

        #expect(NCMediaFilter.favorites.includes(classFile: image, livePhotoFile: "", favorite: true))
        #expect(NCMediaFilter.favorites.includes(classFile: video, livePhotoFile: "", favorite: true))
        #expect(!NCMediaFilter.favorites.includes(classFile: image, livePhotoFile: "", favorite: false))
        #expect(!NCMediaFilter.favorites.includes(classFile: document, livePhotoFile: "", favorite: true))
        // The other filters ignore the favorite flag.
        #expect(NCMediaFilter.photos.includes(classFile: image, livePhotoFile: "", favorite: true))
        #expect(NCMediaFilter.all.includes(classFile: video, livePhotoFile: "", favorite: false))
    }

    @Test
    func searchReturnsTheFavoriteFlag() {
        let request = NCMediaNetwork().getRequestBodySearchMedia(
            href: "/files/user/Photos",
            elementDate: "d:getlastmodified",
            lessDate: "2026-12-11T00:00:00Z",
            greaterDate: "2026-01-01T00:00:00Z",
            limit: "300"
        )

        #expect(request.contains("<favorite xmlns=\"http://owncloud.org/ns\"/>"))
        #expect(!request.contains("<d:eq>"))
    }

    @Test
    func favoritesSearchIsFilteredByTheServer() {
        let request = NCMediaNetwork().getRequestBodySearchMedia(
            href: "/files/user/Photos",
            elementDate: "d:getlastmodified",
            lessDate: "2026-12-11T00:00:00Z",
            greaterDate: "2026-01-01T00:00:00Z",
            limit: "300",
            favoritesOnly: true
        )
        let compact = request.filter { !$0.isWhitespace }

        #expect(compact.contains("<d:eq><d:prop><oc:favorite/></d:prop><d:literal>1</d:literal></d:eq>"))
    }

    @Test(arguments: [NCMediaFilter.all, .photos, .videos, .favorites])
    func liveVideoPartIsNeverAVideoOfItsOwn(filter: NCMediaFilter) {
        #expect(!filter.includes(classFile: NKTypeClassFile.video.rawValue, livePhotoFile: "IMG_0001.HEIC", favorite: true))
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
        #expect(format(.favorites).contains("favorite == 1"))
        #expect(!format(.all).contains("favorite"))
    }
}
