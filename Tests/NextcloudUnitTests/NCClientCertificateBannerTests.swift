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

    @Test("A 403 from a host that never asked for a certificate shows no banner", arguments: [true, false])
    func forbiddenWithoutCertificateRequestShowsNoBanner(isServerStatus: Bool) {
        #expect(!NCService.showsClientCertificateBanner(for: Self.forbidden, isServerStatus: isServerStatus))
    }

    @Test("Other errors show no banner", arguments: [true, false])
    func otherErrorsShowNoBanner(isServerStatus: Bool) {
        #expect(!NCService.showsClientCertificateBanner(for: Self.unauthorized, isServerStatus: isServerStatus))
        #expect(!NCService.showsClientCertificateBanner(for: .success, isServerStatus: isServerStatus))
    }

    @Test("A certificate error blocks the app every time")
    @MainActor
    func certificateErrorBlocks() {
        let banner = NCClientCertificateBanner()
        let scene = ObjectIdentifier(banner)
        let account = "admin https://cloud.example.com"

        #expect(banner.willShow(for: Self.required, account: account, sceneID: scene) == true)
        #expect(banner.willShow(for: Self.rejected, account: account, sceneID: scene) == true)
        #expect(banner.willShow(for: Self.required, account: account, sceneID: scene) == true)
    }

    @Test("A 403 can be dismissed and shows once per account in every window")
    @MainActor
    func forbiddenShowsOncePerAccount() {
        let banner = NCClientCertificateBanner()
        let scene = ObjectIdentifier(banner)
        let account = "admin https://cloud.example.com"

        #expect(banner.blocks(for: Self.forbidden, account: account, sceneID: scene) == false)
        #expect(banner.willShow(for: Self.forbidden, account: account, sceneID: scene) == false)
        #expect(banner.blocks(for: Self.forbidden, account: account, sceneID: scene) == nil)
        #expect(banner.willShow(for: Self.forbidden, account: account, sceneID: scene) == nil)
        #expect(banner.willShow(for: Self.forbidden, account: "admin https://other.example.com", sceneID: scene) == false)
        #expect(banner.willShow(for: Self.forbidden, account: account, sceneID: ObjectIdentifier(Self.self)) == false)
    }

    @Test("A refused account still gets the blocking banner for a certificate error")
    @MainActor
    func certificateErrorAfterRefusal() {
        let banner = NCClientCertificateBanner()
        let scene = ObjectIdentifier(banner)
        let account = "admin https://cloud.example.com"

        _ = banner.willShow(for: Self.forbidden, account: account, sceneID: scene)

        #expect(banner.willShow(for: Self.required, account: account, sceneID: scene) == true)
    }

    @Test("A missing or rejected certificate says so, whether or not the account has one", arguments: [true, false])
    func certificateErrorText(hasCertificate: Bool) {
        let requiredText = NCClientCertificateBanner.text(for: Self.required, hasCertificate: hasCertificate)
        let rejectedText = NCClientCertificateBanner.text(for: Self.rejected, hasCertificate: hasCertificate)

        #expect(requiredText.title == "_client_certificate_required_")
        #expect(requiredText.message == "_client_certificate_required_message_")
        #expect(rejectedText.title == "_client_certificate_rejected_")
        #expect(rejectedText.message == "_client_certificate_rejected_message_")
    }

    @Test("A 403 only suggests a certificate, to replace or to add")
    func forbiddenText() {
        let withCertificate = NCClientCertificateBanner.text(for: Self.forbidden, hasCertificate: true)
        let withoutCertificate = NCClientCertificateBanner.text(for: Self.forbidden, hasCertificate: false)

        #expect(withCertificate.title == "_client_certificate_access_refused_")
        #expect(withCertificate.message == "_client_certificate_access_refused_replace_message_")
        #expect(withoutCertificate.title == "_client_certificate_access_refused_")
        #expect(withoutCertificate.message == "_client_certificate_access_refused_add_message_")
    }
}
