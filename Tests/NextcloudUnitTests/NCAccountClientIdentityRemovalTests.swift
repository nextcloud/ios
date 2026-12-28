// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

extension NCClientIdentityKeychainTests {
    @Suite("Client certificate of a removed account")
    final class RemovedAccountIdentity {
        private let store = NKClientIdentityStore.inMemory()
        private let preferences = NCPreferences()
        private var accounts: [String] = []

        deinit {
            for account in accounts {
                preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: nil)
            }
        }

        @MainActor
        @Test("A removal the app ended before finishing deletes the certificate at the next launch")
        func finishesDeletion() throws {
            let (account, _) = try boundAccount()

            preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: true)

            NCAccount.finishClientIdentityRemovals(accounts: [], store: store, preferences: preferences)

            #expect(store.identity(forAccount: account) == nil)
            #expect(store.identity(fingerprint: ClientCertificateFixtures.fingerprint) == nil)
            #expect(preferences.pendingClientIdentityRemovals[account] == nil)
        }

        @MainActor
        @Test("A signed-out account's unfinished removal keeps the certificate for its server")
        func finishesRemovalKeepingServerBinding() throws {
            let (account, serverURL) = try boundAccount()

            preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: false)

            NCAccount.finishClientIdentityRemovals(accounts: [], store: store, preferences: preferences)

            #expect(store.identity(forAccount: account) == nil)
            #expect(store.identity(for: serverURL)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(preferences.pendingClientIdentityRemovals[account] == nil)
        }

        @MainActor
        @Test("An account added again since keeps its certificate")
        func keepsReaddedAccount() throws {
            let (account, _) = try boundAccount()

            preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: true)

            NCAccount.finishClientIdentityRemovals(accounts: [account], store: store, preferences: preferences)

            #expect(store.identity(forAccount: account)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(preferences.pendingClientIdentityRemovals[account] == nil)
        }

        @MainActor
        @Test("A finished removal is no longer pending")
        func clearsFinishedRemoval() throws {
            let (account, _) = try boundAccount()

            preferences.setPendingClientIdentityRemoval(account: account, deleteIdentity: true)

            NCAccount.unbindClientIdentity(account: account, deleteIdentity: true, store: store, preferences: preferences)

            #expect(store.identity(forAccount: account) == nil)
            #expect(preferences.pendingClientIdentityRemovals[account] == nil)
        }

        @MainActor
        @Test("Another account on the server that used the certificate without a binding keeps it")
        func keepsCertificateSharedByAnotherAccount() throws {
            let (account, serverURL) = try boundAccount()
            let other = (account: "other \(serverURL.absoluteString)", urlBase: serverURL.absoluteString)
            let elsewhere = (account: "other https://elsewhere.example.com", urlBase: "https://elsewhere.example.com")

            NCAccount.shareClientIdentity(of: account, with: [other, elsewhere], store: store)
            NCAccount.unbindClientIdentity(account: account, deleteIdentity: true, store: store, preferences: preferences)

            #expect(store.identity(forAccount: other.account)?.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(store.identity(forAccount: elsewhere.account) == nil)
        }

        @MainActor
        @Test("A removed account's certificate isn't passed on when the server has another account with its own")
        func passesOnNothingNextToAnotherCertificate() throws {
            let (account, serverURL) = try boundAccount()
            let bound = (account: "bound \(serverURL.absoluteString)", urlBase: serverURL.absoluteString)
            let unbound = (account: "unbound \(serverURL.absoluteString)", urlBase: serverURL.absoluteString)
            let renewed = try store.importPKCS12(ClientCertificateFixtures.renewed, password: ClientCertificateFixtures.password)

            try store.bind(renewed.fingerprint, account: bound.account, serverURL: serverURL)

            NCAccount.shareClientIdentity(of: account, with: [bound, unbound], store: store)
            NCAccount.unbindClientIdentity(account: account, deleteIdentity: true, store: store, preferences: preferences)

            #expect(store.identity(forAccount: unbound.account) == nil)
            #expect(store.identity(for: serverURL, account: unbound.account)?.fingerprint == renewed.fingerprint)
        }

        /// An account on a server of its own, with the fixture certificate bound to it.
        private func boundAccount() throws -> (account: String, serverURL: URL) {
            let urlBase = "https://\(UUID().uuidString.lowercased()).example.com/nextcloud"
            let serverURL = try #require(URL(string: urlBase))
            let account = "admin \(urlBase)"
            let identity = try store.importPKCS12(ClientCertificateFixtures.legacy, password: ClientCertificateFixtures.password)

            accounts.append(account)
            try store.bind(identity.fingerprint, account: account, serverURL: serverURL)

            return (account, serverURL)
        }
    }
}
