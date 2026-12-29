// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Iva Horn
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit

extension NKCapabilities.Capabilities {
    ///
    /// The default expiration date in days the server admin configured for this share type, `0` when none is set.
    ///
    func defaultExpirationDays(for shareType: Int) -> Int {
        switch shareType {
        case NKShare.ShareType.publicLink.rawValue,
            NKShare.ShareType.email.rawValue,
            NKShare.ShareType.guest.rawValue:
            return fileSharingPubExpireDateDays
        case NKShare.ShareType.user.rawValue,
            NKShare.ShareType.group.rawValue,
            NKShare.ShareType.team.rawValue,
            NKShare.ShareType.talkConversation.rawValue:
            return fileSharingInternalExpireDateDays
        case NKShare.ShareType.federatedCloud.rawValue,
            NKShare.ShareType.federatedGroup.rawValue:
            return fileSharingRemoteExpireDateDays
        default:
            return 0
        }
    }

    ///
    /// Whether the server enforces the expiration date for this share type.
    ///
    func isExpirationDateEnforced(for shareType: Int) -> Bool {
        switch shareType {
        case NKShare.ShareType.publicLink.rawValue,
            NKShare.ShareType.email.rawValue,
            NKShare.ShareType.guest.rawValue:
            return fileSharingPubExpireDateEnforced
        case NKShare.ShareType.user.rawValue,
            NKShare.ShareType.group.rawValue,
            NKShare.ShareType.team.rawValue,
            NKShare.ShareType.talkConversation.rawValue:
            return fileSharingInternalExpireDateEnforced
        case NKShare.ShareType.federatedCloud.rawValue,
            NKShare.ShareType.federatedGroup.rawValue:
            return fileSharingRemoteExpireDateEnforced
        default:
            return false
        }
    }

    ///
    /// The expiration date a new share of this type starts with, as midnight UTC: the server admin's default expiration date, `nil` when none is set.
    ///
    func defaultExpirationDate(for shareType: Int, from reference: Date = Date(), calendar: Calendar = .current) -> Date? {
        let days = defaultExpirationDays(for: shareType)
        guard days > 0 else { return nil }
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = .gmt
        // Start from the calendar day the user sees locally, the same day the picker keeps, then add the default days.
        let startDay = utcCalendar.date(from: calendar.dateComponents([.year, .month, .day], from: reference)) ?? reference
        return utcCalendar.date(byAdding: .day, value: days, to: startDay)
    }
}

///
/// Transient data model for describing a share to be used in the share link user interface.
///
/// The persisted counterpart is ``tableShare``.
///
class TransientShare: Shareable {
    var shareType: Int
    var permissions: Int

    var idShare: Int = 0
    var shareWith: String = ""

    var hideDownload: Bool = false
    var password: String = ""
    var label: String = ""
    var note: String = ""
    var expirationDate: NSDate?
    var shareWithDisplayname: String = ""
    var downloadAndSync = false
    var itemType: String = ""

    var attributes: String?

    private init(shareType: Int, metadata: tableMetadata, password: String?) {
        let capabilities = NCNetworking.shared.capabilities[metadata.account] ?? NKCapabilities.Capabilities()

        if metadata.e2eEncrypted, capabilities.e2EEApiVersion == "1.2" {
            self.permissions = NKShare.Permission.create.rawValue
        } else {
            self.permissions = capabilities.fileSharingDefaultPermission & metadata.sharePermissionsCollaborationServices
        }

        self.shareType = shareType

        self.itemType = metadata.isDirectory ? NCShareCommon.itemTypeFolder : NCShareCommon.itemTypeFile

        // Show the server's default expiration date right away, instead of only silently applying it after saving.
        self.expirationDate = capabilities.defaultExpirationDate(for: shareType) as NSDate?

        if let password = password {
            self.password = password
        }
    }

    convenience init(sharee: NKSharee, metadata: tableMetadata, password: String?) {
        self.init(shareType: sharee.shareType, metadata: metadata, password: password)
        self.shareWith = sharee.shareWith
    }

    static func shareLink(metadata: tableMetadata, password: String?) -> TransientShare {
        TransientShare(shareType: NKShare.ShareType.publicLink.rawValue, metadata: metadata, password: password)
    }
}
