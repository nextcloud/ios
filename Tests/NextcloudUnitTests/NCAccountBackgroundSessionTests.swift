// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Accounts of background sessions")
struct NCAccountBackgroundSessionTests {
    private let nkCommon = NextcloudKit.shared.nkCommonInstance
    private let accounts = ["admin https://cloud.example.com",
                            "admin https://cloud.example.com/nextcloud",
                            "user https://other.example.com"]

    @Test("Each background session of an account maps to it, even when another account's name starts the same")
    func accountSessions() {
        let sessions = [nkCommon.identifierSessionDownloadBackground,
                        nkCommon.identifierSessionUploadBackground,
                        nkCommon.identifierSessionUploadBackgroundWWan]

        for session in sessions {
            for account in accounts {
                let identifier = nkCommon.getSessionConfigurationIdentifier(session, account: account)

                #expect(NCAccount.account(forBackgroundSessionIdentifier: identifier, among: accounts) == account)
            }
        }
    }

    @Test("The File Provider's shared sessions belong to no account")
    func extensionSessions() {
        #expect(NCAccount.account(forBackgroundSessionIdentifier: nkCommon.identifierSessionDownloadBackgroundExt, among: accounts) == nil)
        #expect(NCAccount.account(forBackgroundSessionIdentifier: nkCommon.identifierSessionUploadBackgroundExt, among: accounts) == nil)
    }

    @Test("A session of a removed account belongs to no account")
    func removedAccount() {
        let identifier = nkCommon.getSessionConfigurationIdentifier(nkCommon.identifierSessionUploadBackground, account: "removed https://cloud.example.com")

        #expect(NCAccount.account(forBackgroundSessionIdentifier: identifier, among: accounts) == nil)
    }
}
