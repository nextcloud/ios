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

        #expect(banner.willShow(for: Self.forbidden, account: account, sceneID: scene) == false)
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
}
