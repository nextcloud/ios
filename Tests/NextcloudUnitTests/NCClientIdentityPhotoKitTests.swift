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
    func boundAccountPresentsCertificate() throws {
        let (account, urlBase) = try boundAccount()

        #expect(NCClientIdentity.presentsCertificate(account: account, urlBase: urlBase, store: store))
    }

    @Test("An account without a certificate may use PhotoKit")
    func accountWithoutCertificate() {
        let urlBase = "https://\(UUID().uuidString.lowercased()).example.com/nextcloud"

        #expect(!NCClientIdentity.presentsCertificate(account: "admin \(urlBase)", urlBase: urlBase, store: store))
    }

    @Test("Another account's certificate on another server doesn't keep an account off PhotoKit")
    func otherServerCertificate() throws {
        _ = try boundAccount()

        let urlBase = "https://\(UUID().uuidString.lowercased()).example.com/nextcloud"

        #expect(!NCClientIdentity.presentsCertificate(account: "admin \(urlBase)", urlBase: urlBase, store: store))
    }

    @Test("A removed certificate lets the account use PhotoKit again")
    func removedCertificate() throws {
        let (account, urlBase) = try boundAccount()

        try store.unbind(account: account, deleteIdentity: true)

        #expect(!NCClientIdentity.presentsCertificate(account: account, urlBase: urlBase, store: store))
    }

    @Test("A server address without a host presents nothing")
    func serverAddressWithoutHost() throws {
        let (account, _) = try boundAccount()

        #expect(!NCClientIdentity.presentsCertificate(account: account, urlBase: "cloud", store: store))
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
