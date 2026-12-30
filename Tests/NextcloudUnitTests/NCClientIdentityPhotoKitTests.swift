// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

/// PhotoKit upload jobs can't present a client certificate, so Auto Upload stays in the app for accounts that present one.
@Suite("Client certificate and PhotoKit upload")
struct NCClientIdentityPhotoKitTests {
    private let store = NKClientIdentityStore.inMemory()

    @Test("An account with a certificate for its server keeps its uploads off PhotoKit")
    func boundAccountStaysOffPhotoKit() throws {
        let (account, urlBase) = try boundAccount()

        #expect(!NCClientIdentity.allowsPhotoKitUpload(account: account, urlBase: urlBase, store: store))
    }

    @Test("An account without a certificate may use PhotoKit, also next to an account that has one")
    func otherServerCertificate() throws {
        _ = try boundAccount()

        let urlBase = "https://\(UUID().uuidString.lowercased()).example.com/nextcloud"

        #expect(NCClientIdentity.allowsPhotoKitUpload(account: "admin \(urlBase)", urlBase: urlBase, store: store))
    }

    /// An account on a server of its own, with the fixture certificate bound to it.
    private func boundAccount() throws -> (account: String, urlBase: String) {
        let urlBase = "https://\(UUID().uuidString.lowercased()).example.com/nextcloud"
        let serverURL = try #require(URL(string: urlBase))
        let account = "admin \(urlBase)"
        let identity = try store.importPKCS12(ClientCertificateFixtures.legacy, password: ClientCertificateFixtures.password)

        try store.bind(identity.fingerprint, account: account, serverURL: serverURL)

        return (account, urlBase)
    }
}
