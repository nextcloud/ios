// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Security
import Testing
@testable import Nextcloud

extension NCClientIdentityKeychainTests {
    @Suite("Identity store")
    final class Store {
        private let store = NCClientIdentityKeychainTests.store

        init() {
            NCClientIdentityKeychainTests.removeFixtures()
        }

        deinit {
            NCClientIdentityKeychainTests.removeFixtures()
        }

        @Test("A legacy file imports with its subject, issuer, expiry and intermediates")
        func importsLegacyFile() throws {
            let identity = try importIdentity(ClientCertificateFixtures.legacy)

            #expect(identity.fingerprint == ClientCertificateFixtures.fingerprint)
            #expect(identity.subject == "Test Client")
            #expect(identity.issuer == "Test Intermediate CA")
            #expect(identity.notValidAfter == ClientCertificateFixtures.notValidAfter)
            #expect(identity.hasIntermediates)
            #expect(!identity.isExpired)
            #expect(store.identity(fingerprint: identity.fingerprint) == identity)
        }

        @Test("A modern file imports as the same identity as the legacy file of its certificate", .enabled(if: ClientCertificateFixtures.readsModernFormat))
        func importsModernFile() throws {
            let legacy = try importIdentity(ClientCertificateFixtures.legacy)
            let modern = try importIdentity(ClientCertificateFixtures.modern)

            #expect(modern == legacy)
            #expect(store.identity(fingerprint: ClientCertificateFixtures.fingerprint) == modern)
        }

        @Test("Importing the same file twice keeps one identity")
        func importsSameFileTwice() throws {
            let first = try importIdentity(ClientCertificateFixtures.legacy)
            let second = try importIdentity(ClientCertificateFixtures.legacy)

            #expect(second == first)

            let (account, serverURL) = try uniqueAccount()

            try store.bind(first.fingerprint, account: account, serverURL: serverURL)
            try store.unbind(account: account, deleteIdentity: true)

            #expect(store.identity(fingerprint: first.fingerprint) == nil)
        }

        @Test("A renewed certificate with the same private key imports as an identity of its own")
        func importsRenewedCertificate() throws {
            let original = try importIdentity(ClientCertificateFixtures.legacy)
            let renewed = try importIdentity(ClientCertificateFixtures.renewed)

            #expect(renewed.fingerprint == ClientCertificateFixtures.renewedFingerprint)
            #expect(renewed.hasIntermediates)
            #expect(store.identity(fingerprint: original.fingerprint) == original)
            #expect(store.identity(fingerprint: renewed.fingerprint) == renewed)
        }

        @Test("A bound identity is presented to the account's server and deleted with its binding")
        func bindsAndDeletes() throws {
            let identity = try importIdentity(ClientCertificateFixtures.legacy)
            let (account, serverURL) = try uniqueAccount()

            try store.bind(identity.fingerprint, account: account, serverURL: serverURL)

            #expect(store.identity(forAccount: account) == identity)
            #expect(store.identity(for: serverURL, account: account)?.fingerprint == identity.fingerprint)

            try store.unbind(account: account, deleteIdentity: true)

            #expect(store.identity(forAccount: account) == nil)
            #expect(store.identity(fingerprint: identity.fingerprint) == nil)
            #expect(store.identity(for: serverURL) == nil)
        }

        @Test("Unbinding without deleting keeps the identity for the account's server")
        func unbindKeepsServerBinding() throws {
            let identity = try importIdentity(ClientCertificateFixtures.legacy)
            let (account, serverURL) = try uniqueAccount()

            try store.bind(identity.fingerprint, account: account, serverURL: serverURL)
            try store.unbind(account: account, deleteIdentity: false)

            #expect(store.identity(forAccount: account) == nil)
            #expect(store.identity(fingerprint: identity.fingerprint) == identity)
            #expect(store.identity(for: serverURL)?.fingerprint == identity.fingerprint)
        }

        @Test("Removing one of two identities that share a private key keeps the other usable")
        func removingIdentityKeepsSharedKey() throws {
            let original = try importIdentity(ClientCertificateFixtures.legacy)
            let renewed = try importIdentity(ClientCertificateFixtures.renewed)
            let (originalAccount, originalURL) = try uniqueAccount()
            let (renewedAccount, renewedURL) = try uniqueAccount()

            try store.bind(original.fingerprint, account: originalAccount, serverURL: originalURL)
            try store.bind(renewed.fingerprint, account: renewedAccount, serverURL: renewedURL)
            try store.unbind(account: originalAccount, deleteIdentity: true)

            #expect(store.identity(forAccount: originalAccount) == nil)
            #expect(store.identity(fingerprint: original.fingerprint) == nil)
            #expect(store.identity(forAccount: renewedAccount) == renewed)

            let renewedChallenge = try challenge(for: renewedURL)
            let answer = store.resolve(renewedChallenge, account: renewedAccount)
            let identity = try #require(answer.credential?.identity)
            var privateKey: SecKey?
            let status = SecIdentityCopyPrivateKey(identity, &privateKey)

            #expect(answer.disposition == .useCredential)
            #expect(status == errSecSuccess)
            #expect(privateKey != nil)
        }

        @Test("Removing everything deletes every identity and binding")
        func removesAll() throws {
            let original = try importIdentity(ClientCertificateFixtures.legacy)
            let renewed = try importIdentity(ClientCertificateFixtures.renewed)
            let (account, serverURL) = try uniqueAccount()
            let (_, loginURL) = try uniqueAccount()

            try store.bind(original.fingerprint, account: account, serverURL: serverURL)
            try store.setLoginAttempt(renewed.fingerprint, hosts: [loginURL])
            try store.removeAll()

            #expect(store.identity(forAccount: account) == nil)
            #expect(store.identity(fingerprint: original.fingerprint) == nil)
            #expect(store.identity(fingerprint: renewed.fingerprint) == nil)
            #expect(store.identity(for: serverURL) == nil)
            #expect(store.identity(for: loginURL) == nil)
        }

        @Test("A challenge from the bound server gets the identity with its intermediate certificate, other hosts and ports get none")
        func resolvesOnlyBoundServer() throws {
            let identity = try importIdentity(ClientCertificateFixtures.legacy)
            let (account, serverURL) = try uniqueAccount()
            let host = try #require(serverURL.host)
            let serverChallenge = try challenge(for: serverURL)

            try store.bind(identity.fingerprint, account: account, serverURL: serverURL)

            let answer = store.resolve(serverChallenge, account: account)
            let intermediate = try #require(answer.credential?.certificates.first)
            let intermediateSubject = SecCertificateCopySubjectSummary(intermediate as! SecCertificate) as String?

            #expect(answer.disposition == .useCredential)
            #expect(answer.credential?.identity != nil)
            #expect(answer.credential?.certificates.count == 1)
            #expect(intermediateSubject == "Test Intermediate CA")

            // A login of no account yet, e.g. a second user, still gets the identity bound on that server.
            #expect(store.resolve(serverChallenge, account: nil).disposition == .useCredential)

            let thirdParty = AuthenticationChallengeSenderStub.challenge(host: "third-party-\(host)", authenticationMethod: NSURLAuthenticationMethodClientCertificate)
            let otherPort = AuthenticationChallengeSenderStub.challenge(host: host, port: 8443, authenticationMethod: NSURLAuthenticationMethodClientCertificate)

            for foreignChallenge in [thirdParty, otherPort] {
                let refusal = store.resolve(foreignChallenge, account: account)

                #expect(refusal.disposition == .performDefaultHandling)
                #expect(refusal.credential == nil)
            }
        }

        private func importIdentity(_ data: Data) throws -> NKClientIdentity {
            try store.importPKCS12(data, password: ClientCertificateFixtures.password)
        }

        /// A user on a server of its own, so no binding of another test applies.
        private func uniqueAccount() throws -> (account: String, serverURL: URL) {
            let urlBase = "https://\(UUID().uuidString.lowercased()).example.com/nextcloud"
            let serverURL = try #require(URL(string: urlBase))

            return ("admin \(urlBase)", serverURL)
        }

        private func challenge(for serverURL: URL) throws -> URLAuthenticationChallenge {
            let host = try #require(serverURL.host)

            return AuthenticationChallengeSenderStub.challenge(host: host, authenticationMethod: NSURLAuthenticationMethodClientCertificate)
        }
    }
}
