// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

extension NCClientIdentityKeychainTests {
    @Suite("Legacy client certificate migration")
    final class LegacyMigration {
        private let store = NKClientIdentityStore.inMemory()
        private let preferences = NCPreferences()
        private var accounts: [NCLegacyClientCertificateMigration.Account] = []

        deinit {
            for account in accounts {
                try? preferences.removeLegacyClientCertificate(account: account.account)
            }
        }

        @Test("A stored certificate moves into the identity store for its account's server, and the legacy copy is removed")
        func migratesCertificate() throws {
            let account = try legacyAccount(password: ClientCertificateFixtures.password)
            let serverURL = try #require(URL(string: account.urlBase))

            NCLegacyClientCertificateMigration.migrate([account], store: store, preferences: preferences)

            let identity = try #require(store.identity(forAccount: account.account))

            #expect(identity.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(!identity.isMissing)
            #expect(identity.hasIntermediates)
            #expect(store.identity(for: serverURL, account: account.account)?.fingerprint == identity.fingerprint)
            #expect(try legacyItemsAreGone(for: account))
        }

        @Test("A certificate stored without a password opens with an empty one")
        func migratesCertificateWithoutPassword() throws {
            let account = try legacyAccount(data: ClientCertificateFixtures.passwordless, password: nil)

            NCLegacyClientCertificateMigration.migrate([account], store: store, preferences: preferences)

            #expect(store.identity(forAccount: account.account)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(try legacyItemsAreGone(for: account))
        }

        @Test("A certificate that can't be opened is kept for the next launch", arguments: ["wrong", nil] as [String?])
        func keepsUnreadableCertificate(password: String?) throws {
            let account = try legacyAccount(password: password)

            NCLegacyClientCertificateMigration.migrate([account], store: store, preferences: preferences)

            let legacyCertificate = try #require(try preferences.legacyClientCertificate(account: account.account))

            #expect(store.identity(forAccount: account.account) == nil)
            #expect(legacyCertificate.data == ClientCertificateFixtures.legacy)
            #expect(legacyCertificate.password == password)
        }

        @Test("A certificate whose server address has no host is kept for the next launch")
        func keepsCertificateWithoutServerHost() throws {
            let account = NCLegacyClientCertificateMigration.Account(account: "admin \(UUID().uuidString)", urlBase: "cloud")

            try seedLegacyCertificate(for: account, password: ClientCertificateFixtures.password)

            NCLegacyClientCertificateMigration.migrate([account], store: store, preferences: preferences)

            #expect(store.identity(forAccount: account.account) == nil)
            #expect(try preferences.legacyClientCertificate(account: account.account) != nil)
        }

        @Test("An account that fails doesn't stop the next one")
        func continuesAfterFailure() throws {
            let failing = try legacyAccount(password: "wrong")
            let account = try legacyAccount(password: ClientCertificateFixtures.password)

            NCLegacyClientCertificateMigration.migrate([failing, account], store: store, preferences: preferences)

            #expect(try preferences.legacyClientCertificate(account: failing.account) != nil)
            #expect(store.identity(forAccount: account.account)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(try legacyItemsAreGone(for: account))
        }

        @Test("An identity the account already has is kept, and only the legacy copy is removed")
        func keepsBoundIdentity() throws {
            let account = try legacyAccount(password: ClientCertificateFixtures.password)
            let serverURL = try #require(URL(string: account.urlBase))
            let renewed = try store.importPKCS12(ClientCertificateFixtures.renewed, password: ClientCertificateFixtures.password)

            try store.bind(renewed.fingerprint, account: account.account, serverURL: serverURL)

            NCLegacyClientCertificateMigration.migrate([account], store: store, preferences: preferences)

            #expect(store.identity(forAccount: account.account) == renewed)
            #expect(store.identity(fingerprint: ClientCertificateFixtures.fingerprint) == nil)
            #expect(try legacyItemsAreGone(for: account))
        }

        @Test("An account without a stored certificate is left alone")
        func ignoresAccountWithoutCertificate() {
            let host = "\(UUID().uuidString.lowercased()).example.com"
            let account = NCLegacyClientCertificateMigration.Account(account: "admin https://\(host)", urlBase: "https://\(host)")

            NCLegacyClientCertificateMigration.migrate([account], store: store, preferences: preferences)

            #expect(store.identity(forAccount: account.account) == nil)
        }

        /// An account on its own host, with a subpath, and the legacy items older versions stored for it.
        private func legacyAccount(data: Data = ClientCertificateFixtures.legacy, password: String?) throws -> NCLegacyClientCertificateMigration.Account {
            let urlBase = "https://\(UUID().uuidString.lowercased()).example.com/nextcloud"
            let account = NCLegacyClientCertificateMigration.Account(account: "admin \(urlBase)", urlBase: urlBase)

            try seedLegacyCertificate(for: account, data: data, password: password)

            return account
        }

        private func seedLegacyCertificate(for account: NCLegacyClientCertificateMigration.Account, data: Data = ClientCertificateFixtures.legacy, password: String?) throws {
            accounts.append(account)

            try preferences.keychain.set(data, key: "ClientCertificateData" + account.account)

            if let password {
                try preferences.keychain.set(password, key: "ClientCertificatePassword" + account.account)
            } else {
                try preferences.keychain.remove("ClientCertificatePassword" + account.account)
            }
        }

        private func legacyItemsAreGone(for account: NCLegacyClientCertificateMigration.Account) throws -> Bool {
            let data = try preferences.keychain.getData("ClientCertificateData" + account.account)
            let password = try preferences.keychain.get("ClientCertificatePassword" + account.account)

            return data == nil && password == nil
        }
    }
}
