// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Media timeline filter")
struct NCMediaFilterTests {
    @Test(arguments: [NCMediaFilter.photos, .videos, .favorites, .onThisDay])
    func tappingAFilterSelectsIt(filter: NCMediaFilter) {
        #expect(NCMediaFilter.all.toggled(filter) == filter)
    }

    @Test(arguments: [NCMediaFilter.photos, .videos, .favorites, .onThisDay])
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

        #expect(NCMediaFilter.all.includes(classFile: image, livePhotoFile: "", favorite: false, date: .now))
        #expect(NCMediaFilter.all.includes(classFile: video, livePhotoFile: "", favorite: false, date: .now))
        #expect(!NCMediaFilter.all.includes(classFile: document, livePhotoFile: "", favorite: false, date: .now))

        #expect(NCMediaFilter.photos.includes(classFile: image, livePhotoFile: "", favorite: false, date: .now))
        #expect(!NCMediaFilter.photos.includes(classFile: video, livePhotoFile: "", favorite: false, date: .now))

        #expect(NCMediaFilter.videos.includes(classFile: video, livePhotoFile: "", favorite: false, date: .now))
        #expect(!NCMediaFilter.videos.includes(classFile: image, livePhotoFile: "", favorite: false, date: .now))
    }

    @Test
    func favoritesKeepOnlyFavoriteMedia() {
        let image = NKTypeClassFile.image.rawValue
        let video = NKTypeClassFile.video.rawValue
        let document = NKTypeClassFile.document.rawValue

        #expect(NCMediaFilter.favorites.includes(classFile: image, livePhotoFile: "", favorite: true, date: .now))
        #expect(NCMediaFilter.favorites.includes(classFile: video, livePhotoFile: "", favorite: true, date: .now))
        #expect(!NCMediaFilter.favorites.includes(classFile: image, livePhotoFile: "", favorite: false, date: .now))
        #expect(!NCMediaFilter.favorites.includes(classFile: document, livePhotoFile: "", favorite: true, date: .now))
        // The other filters ignore the favorite flag.
        #expect(NCMediaFilter.photos.includes(classFile: image, livePhotoFile: "", favorite: true, date: .now))
        #expect(NCMediaFilter.all.includes(classFile: video, livePhotoFile: "", favorite: false, date: .now))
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

    @Test
    func onThisDayCoversAWeekInEachOfThePastTwentyYears() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Rome"))
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15)))

        let intervals = NCMediaFilter.onThisDayIntervals(today: today, calendar: calendar)

        #expect(intervals.count == 20)
        #expect(intervals.first?.start == calendar.date(from: DateComponents(year: 2025, month: 12, day: 8)))
        #expect(intervals.first?.end == calendar.date(from: DateComponents(year: 2025, month: 12, day: 15)))
        #expect(intervals.last?.start == calendar.date(from: DateComponents(year: 2006, month: 12, day: 8)))
    }

    @Test
    func onThisDayCrossesTheYearAndHandlesLeapDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))

        let newYear = try #require(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))
        let lastYear = try #require(NCMediaFilter.onThisDayIntervals(today: newYear, calendar: calendar).first)
        #expect(lastYear.start == calendar.date(from: DateComponents(year: 2025, month: 12, day: 29)))
        #expect(lastYear.end == calendar.date(from: DateComponents(year: 2026, month: 1, day: 5)))

        // Years without 29 February use 28 February.
        let leapDay = try #require(calendar.date(from: DateComponents(year: 2028, month: 2, day: 29)))
        let intervals = NCMediaFilter.onThisDayIntervals(today: leapDay, calendar: calendar)
        #expect(intervals[0].start == calendar.date(from: DateComponents(year: 2027, month: 2, day: 25)))
        #expect(intervals[3].start == calendar.date(from: DateComponents(year: 2024, month: 2, day: 26)))
    }

    @Test
    func onThisDayKeepsOnlyMediaFromThoseDays() throws {
        let image = NKTypeClassFile.image.rawValue
        let document = NKTypeClassFile.document.rawValue
        let calendar = Calendar.current
        let lastYear = try #require(calendar.date(byAdding: .year, value: -1, to: .now))
        let lastYearPlusAWeek = try #require(calendar.date(byAdding: .day, value: 7, to: lastYear))

        #expect(NCMediaFilter.onThisDay.includes(classFile: image, livePhotoFile: "", favorite: false, date: lastYear))
        #expect(!NCMediaFilter.onThisDay.includes(classFile: image, livePhotoFile: "", favorite: false, date: .now))
        #expect(!NCMediaFilter.onThisDay.includes(classFile: image, livePhotoFile: "", favorite: false, date: lastYearPlusAWeek))
        #expect(!NCMediaFilter.onThisDay.includes(classFile: document, livePhotoFile: "", favorite: false, date: lastYear))
    }

    @Test
    func onThisDaySearchIsFilteredByTheServer() {
        let request = NCMediaNetwork().getRequestBodySearchMedia(
            href: "/files/user/Photos",
            elementDate: "nc:metadata-photos-original_date_time",
            lessDate: "1800000000",
            greaterDate: "1",
            limit: "300",
            days: [(start: "1733616000", end: "1734220800"), (start: "1702080000", end: "1702684800")]
        )
        let compact = request.filter { !$0.isWhitespace }
        let firstDay = "<d:and><d:gte><d:prop><nc:metadata-photos-original_date_time/></d:prop><d:literal>1733616000</d:literal></d:gte>"
            + "<d:lt><d:prop><nc:metadata-photos-original_date_time/></d:prop><d:literal>1734220800</d:literal></d:lt></d:and>"

        #expect(compact.contains("<d:or>" + firstDay))
        #expect(compact.contains("<d:literal>1702684800</d:literal></d:lt></d:and></d:or>"))
        #expect(!NCMediaNetwork().getRequestBodySearchMedia(href: "/files/user/Photos", elementDate: "d:getlastmodified",
                                                            lessDate: "a", greaterDate: "b", limit: "1").contains("<d:lt>"))
    }

    @Test(arguments: [NCMediaFilter.all, .photos, .videos, .favorites, .onThisDay])
    func liveVideoPartIsNeverAVideoOfItsOwn(filter: NCMediaFilter) {
        #expect(!filter.includes(classFile: NKTypeClassFile.video.rawValue, livePhotoFile: "IMG_0001.HEIC", favorite: true, date: .now))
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

        let onThisDay = NCMedia.getMediaPredicate(session: session, mediaPath: "/Photos", filter: .onThisDay, dateSort: .captured).predicateFormat
        #expect(onThisDay.contains("datePhotosOriginal >= CAST("))
        #expect(!format(.all).contains("datePhotosOriginal"))
    }
}
