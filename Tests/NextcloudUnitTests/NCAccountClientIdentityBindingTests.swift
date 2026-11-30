// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

extension NCClientIdentityKeychainTests {
    @Suite("Client certificate of a new account")
    final class NewAccountBinding {
        private let store = NCClientIdentity.store
        private let preferences = NCPreferences()
        private var accounts: [String] = []

        init() {
            NCClientIdentityKeychainTests.removeFixtures()
        }

        deinit {
            for account in accounts {
                try? preferences.removeLegacyClientCertificate(account: account)
            }

            NCClientIdentityKeychainTests.removeFixtures()
        }

        @Test("A stored account gets the certificate its login presented, which moves from the login to the account's server")
        func bindsStoredAccount() throws {
            let login = try loginAttempt()

            NCAccount.adoptClientIdentity(ClientCertificateFixtures.fingerprint, account: login.account, urlBase: login.urlBase, isAccountStored: true, store: store, preferences: preferences)

            #expect(store.identity(forAccount: login.account)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(store.identity(for: login.serverURL, account: login.account)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(store.identity(for: login.loginURL) == nil)
        }

        @Test("An account that wasn't stored gets no binding, and the login keeps the certificate, so trying again needs no import")
        func skipsUnstoredAccount() throws {
            let login = try loginAttempt()

            NCAccount.adoptClientIdentity(ClientCertificateFixtures.fingerprint, account: login.account, urlBase: login.urlBase, isAccountStored: false, store: store, preferences: preferences)

            #expect(store.identity(forAccount: login.account) == nil)
            #expect(store.identity(for: login.serverURL)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(store.identity(for: login.loginURL)?.fingerprint == ClientCertificateFixtures.fingerprint)
        }

        @Test("A login without a certificate binds nothing")
        func skipsLoginWithoutCertificate() throws {
            let login = try loginAttempt()

            NCAccount.adoptClientIdentity(nil, account: login.account, urlBase: login.urlBase, isAccountStored: true, store: store, preferences: preferences)

            #expect(store.identity(forAccount: login.account) == nil)
        }

        @Test("A binding that fails leaves the certificate with the login")
        func keepsLoginAttemptWhenBindingFails() throws {
            let login = try loginAttempt()

            // A server address without a host can't be bound.
            NCAccount.adoptClientIdentity(ClientCertificateFixtures.fingerprint, account: login.account, urlBase: "cloud", isAccountStored: true, store: store, preferences: preferences)

            #expect(store.identity(forAccount: login.account) == nil)
            #expect(store.identity(for: login.loginURL)?.fingerprint == ClientCertificateFixtures.fingerprint)
        }

        @Test("A legacy certificate of a removed account with the same name is dropped, so it's never migrated into the new one", arguments: [true, false])
        func dropsLegacyCertificate(isAccountStored: Bool) throws {
            let login = try loginAttempt()

            try preferences.keychain.set(ClientCertificateFixtures.legacy, key: "ClientCertificateData" + login.account)
            try preferences.keychain.set(ClientCertificateFixtures.password, key: "ClientCertificatePassword" + login.account)

            NCAccount.adoptClientIdentity(ClientCertificateFixtures.fingerprint, account: login.account, urlBase: login.urlBase, isAccountStored: isAccountStored, store: store, preferences: preferences)

            #expect(try preferences.legacyClientCertificate(account: login.account) == nil)
        }

        /// An imported certificate presented to a new server and to its login page on another host.
        private func loginAttempt() throws -> (account: String, urlBase: String, serverURL: URL, loginURL: URL) {
            let host = "\(UUID().uuidString.lowercased()).example.com"
            let urlBase = "https://\(host)/nextcloud"
            let serverURL = try #require(URL(string: urlBase))
            let loginURL = try #require(URL(string: "https://login.\(host)/flow"))
            let identity = try store.importPKCS12(ClientCertificateFixtures.legacy, password: ClientCertificateFixtures.password)
            let account = "admin \(urlBase)"

            accounts.append(account)
            try store.setLoginAttempt(identity.fingerprint, hosts: [serverURL, loginURL])

            return (account, urlBase, serverURL, loginURL)
        }
    }
}
