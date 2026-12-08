// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Client certificate banner")
struct NCClientCertificateBannerTests {
    private static let required = NKError(errorCode: NSURLErrorClientCertificateRequired, kind: .clientCertificateRequired)
    private static let rejected = NKError(errorCode: NSURLErrorClientCertificateRejected, kind: .clientCertificateRejected)
    private static let forbidden = NKError(errorCode: 403, kind: .forbidden)
    private static let unauthorized = NKError(errorCode: 401, kind: .unauthorized)

    @Test("A certificate error shows the banner from any request", arguments: [true, false])
    func certificateErrorShowsBanner(isServerStatus: Bool) {
        #expect(NCService.showsClientCertificateBanner(for: Self.required, isServerStatus: isServerStatus))
        #expect(NCService.showsClientCertificateBanner(for: Self.rejected, isServerStatus: isServerStatus))
    }

    @Test("A 403 shows the banner only from the server status, which Nextcloud itself never refuses")
    func forbiddenShowsBannerOnlyForServerStatus() {
        #expect(NCService.showsClientCertificateBanner(for: Self.forbidden, isServerStatus: true))
        #expect(!NCService.showsClientCertificateBanner(for: Self.forbidden, isServerStatus: false))
    }

    @Test("Other errors show no banner", arguments: [true, false])
    func otherErrorsShowNoBanner(isServerStatus: Bool) {
        #expect(!NCService.showsClientCertificateBanner(for: Self.unauthorized, isServerStatus: isServerStatus))
        #expect(!NCService.showsClientCertificateBanner(for: .success, isServerStatus: isServerStatus))
    }

    @Test("A certificate error blocks the app every time")
    func certificateErrorBlocks() {
        let account = "admin https://cloud.example.com"

        #expect(clientCertificateBannerBlocks(for: Self.required, account: account, refusedAccounts: []) == true)
        #expect(clientCertificateBannerBlocks(for: Self.rejected, account: account, refusedAccounts: [account]) == true)
    }

    @Test("A 403 can be dismissed and shows once per account in a launch")
    func forbiddenShowsOncePerAccount() {
        let account = "admin https://cloud.example.com"

        #expect(clientCertificateBannerBlocks(for: Self.forbidden, account: account, refusedAccounts: []) == false)
        #expect(clientCertificateBannerBlocks(for: Self.forbidden, account: account, refusedAccounts: [account]) == nil)
        #expect(clientCertificateBannerBlocks(for: Self.forbidden, account: account, refusedAccounts: ["admin https://other.example.com"]) == false)
    }

    @Test("A missing or rejected certificate says so, whether or not the account has one", arguments: [true, false])
    func certificateErrorText(hasCertificate: Bool) {
        let requiredText = clientCertificateBannerText(for: Self.required, hasCertificate: hasCertificate)
        let rejectedText = clientCertificateBannerText(for: Self.rejected, hasCertificate: hasCertificate)

        #expect(requiredText.title == "_client_certificate_required_")
        #expect(requiredText.message == "_client_certificate_required_message_")
        #expect(rejectedText.title == "_client_certificate_rejected_")
        #expect(rejectedText.message == "_client_certificate_rejected_message_")
    }

    @Test("A 403 only suggests a certificate, to replace or to add")
    func forbiddenText() {
        let withCertificate = clientCertificateBannerText(for: Self.forbidden, hasCertificate: true)
        let withoutCertificate = clientCertificateBannerText(for: Self.forbidden, hasCertificate: false)

        #expect(withCertificate.title == "_client_certificate_access_refused_")
        #expect(withCertificate.message == "_client_certificate_access_refused_replace_message_")
        #expect(withoutCertificate.title == "_client_certificate_access_refused_")
        #expect(withoutCertificate.message == "_client_certificate_access_refused_add_message_")
    }
}
