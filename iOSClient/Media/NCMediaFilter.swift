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
    case onThisDay

    /// How many past years "On this day" looks back, and how many days before and after
    /// today's date it shows in each of them. Same as the web Photos app.
    static let onThisDayYears = 20
    static let onThisDayDays = 3

    /// Whether the server filters the media of this view. A matching file can be anywhere in
    /// the timeline, so the view asks the server for the latest matches on every search.
    var isFilteredByServer: Bool {
        self == .favorites || self == .onThisDay
    }

    /// The days shown by "On this day": the same day as `today`, give or take three days,
    /// in each of the past 20 years. Each interval starts at midnight and ends at the
    /// midnight that follows its last day (exclusive). On 29 February the past years
    /// without that day use 28 February.
    static func onThisDayIntervals(today: Date = Date(), calendar: Calendar = .current) -> [DateInterval] {
        let startOfToday = calendar.startOfDay(for: today)
        return (1...onThisDayYears).compactMap { years in
            guard let day = calendar.date(byAdding: .year, value: -years, to: startOfToday),
                  let start = calendar.date(byAdding: .day, value: -onThisDayDays, to: day),
                  let end = calendar.date(byAdding: .day, value: onThisDayDays + 1, to: day) else {
                return nil
            }
            return DateInterval(start: start, end: end)
        }
    }

    /// Returns the filter that is active after the user taps `filter` in the palette.
    func toggled(_ filter: NCMediaFilter) -> NCMediaFilter {
        self == filter ? .all : filter
    }

    /// Whether a file found on the server belongs in the timeline with this filter.
    /// The video part of a Live Photo is never counted as a video of its own.
    /// `date` is the date the timeline is sorted by.
    func includes(classFile: String, livePhotoFile: String, favorite: Bool, date: Date) -> Bool {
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
        case .onThisDay:
            return (isImage || isVideo) && Self.onThisDayIntervals().contains { $0.start <= date && date < $0.end }
        }
    }
}
