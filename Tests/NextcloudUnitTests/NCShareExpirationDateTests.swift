// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Share expiration date")
struct NCShareExpirationDateTests {
    private func utcDate(_ string: String) throws -> Date {
        try #require(try? Date(string, strategy: Date.ISO8601FormatStyle(timeZone: .gmt)))
    }

    @Test("The date picker omits text editing shortcuts")
    @MainActor
    func datePickerOmitsTextShortcuts() {
        let cell = NCShareDateCell(share: NKShare())
        let shortcuts = cell.textField.inputAssistantItem
        #expect(shortcuts.leadingBarButtonGroups.isEmpty)
        #expect(shortcuts.trailingBarButtonGroups.isEmpty)
        #expect(cell.textField.inputView === cell.picker)
        #expect(cell.textField.inputAccessoryView != nil)
    }

    @Test("The picker starts on the share's date, not on today")
    @MainActor
    func pickerStartsOnShareDate() throws {
        let share = NKShare()
        share.expirationDate = try utcDate("2026-12-05T00:00:00Z") as NSDate
        let cell = NCShareDateCell(share: share)
        #expect(cell.picker.date == share.expirationDate! as Date)
    }

    @Test("The server's expiration date is sent back as the same day")
    func serverDateKeepsItsDay() throws {
        // NextcloudKit parses the server's "2026-12-05 23:59:59" as UTC.
        let share = NKShare()
        share.expirationDate = try utcDate("2026-12-05T23:59:59Z") as NSDate
        #expect(share.formattedDateString == "2026-12-05")
    }

    @Test("Days at the end of the year keep their calendar year")
    func endOfYearKeepsYear() throws {
        let share = NKShare()
        share.expirationDate = try utcDate("2026-12-29T00:00:00Z") as NSDate
        #expect(share.formattedDateString == "2026-12-29")
    }

    @Test("No expiration date sends nothing")
    func noDate() {
        #expect(NKShare().formattedDateString == nil)
    }

    @Test("The default expiration date is computed per calendar day in every time zone", arguments: ["Europe/Berlin", "America/Los_Angeles", "Pacific/Kiritimati", "UTC"])
    func defaultExpirationDateKeepsItsDay(timeZoneIdentifier: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: timeZoneIdentifier))

        var capabilities = NKCapabilities.Capabilities()
        capabilities.fileSharingPubExpireDateDays = 7

        // Picked at 23:30 local time: the default must still land on "today plus 7 days" in UTC.
        let reference = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 23, minute: 30)))
        let dueDate = try #require(capabilities.defaultExpirationDate(for: NKShare.ShareType.publicLink.rawValue, from: reference, calendar: calendar))
        let share = NKShare()
        share.expirationDate = dueDate as NSDate
        #expect(share.formattedDateString == "2027-01-04")
    }

    @Test("Without a configured default there is no default date")
    func noDefaultMeansNoDate() {
        var capabilities = NKCapabilities.Capabilities()
        capabilities.fileSharingPubExpireDateDays = 0
        #expect(capabilities.defaultExpirationDate(for: NKShare.ShareType.publicLink.rawValue, from: Date()) == nil)
    }

    @Test("A new link share shows the server's default expiration date right away")
    @MainActor
    func transientSharePrefillsDefaultExpirationDate() throws {
        var capabilities = NKCapabilities.Capabilities()
        capabilities.fileSharingPubExpireDateDays = 7
        let account = "test-default-expiration@https://nextcloud.local"
        NCNetworking.shared.capabilities[account] = capabilities

        let metadata = tableMetadata()
        metadata.account = account

        let share = TransientShare.shareLink(metadata: metadata, password: nil)
        let expected = try #require(capabilities.defaultExpirationDate(for: share.shareType))
        #expect(share.expirationDate == expected as NSDate)
    }

    @Test("A new share without a server default leaves the field empty")
    @MainActor
    func transientShareWithoutDefaultStaysEmpty() {
        let account = "test-no-default-expiration@https://nextcloud.local"
        NCNetworking.shared.capabilities[account] = NKCapabilities.Capabilities()

        let metadata = tableMetadata()
        metadata.account = account

        #expect(TransientShare.shareLink(metadata: metadata, password: nil).expirationDate == nil)
    }

    @Test("The day picked keeps its day in every time zone", arguments: ["Europe/Berlin", "America/Los_Angeles", "Pacific/Kiritimati", "UTC"])
    func pickedDayKeepsItsDay(timeZoneIdentifier: String) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: timeZoneIdentifier))

        for hour in [0, 12, 23] {
            let picked = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 5, hour: hour, minute: 30)))
            let share = NKShare()
            share.expirationDate = NCShareDateCell.expirationDay(from: picked, calendar: calendar) as NSDate
            #expect(share.formattedDateString == "2026-12-05")
            #expect(DateFormatter.shareExpDate.string(from: share.expirationDate! as Date) == DateFormatter.shareExpDate.string(from: try utcDate("2026-12-05T12:00:00Z")))
        }
    }
}
