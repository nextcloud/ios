// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Security
import Testing
@testable import Nextcloud

/// Runs one test at a time, as `removeAll()` would break a parallel test.
@Suite("Client identities in the keychain", .serialized)
final class NCClientIdentityStoreKeychainTests {
    /// A store in the real keychain whose items never touch the app's own certificates.
    private let store = NKClientIdentityStore(accessGroup: nil, namespace: "com.nextcloud.mtls.tests")

    init() {
        // Also what an interrupted run left behind.
        try? store.removeAll()
    }

    deinit {
        try? store.removeAll()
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

    @Test("Importing the same file twice keeps one identity")
    func importsSameFileTwice() throws {
        let first = try importIdentity(ClientCertificateFixtures.legacy)
        let second = try importIdentity(ClientCertificateFixtures.legacy)

        #expect(second == first)

        let (account, serverURL) = try uniqueAccount()

        try store.bind(first.fingerprint, account: account, serverURL: serverURL)
        store.accountRemoved(account)

        #expect(store.identity(fingerprint: first.fingerprint) == nil)
    }

    @Test("A bound identity is presented to the account's server and deleted with its binding")
    func bindsAndDeletes() throws {
        let identity = try importIdentity(ClientCertificateFixtures.legacy)
        let (account, serverURL) = try uniqueAccount()

        try store.bind(identity.fingerprint, account: account, serverURL: serverURL)

        #expect(store.identity(forAccount: account) == identity)
        #expect(store.identity(for: serverURL, account: account)?.fingerprint == identity.fingerprint)

        store.accountRemoved(account)

        #expect(store.identity(forAccount: account) == nil)
        #expect(store.identity(fingerprint: identity.fingerprint) == nil)
        #expect(store.identity(for: serverURL) == nil)
    }

    @Test("Removing one of two identities that share a private key keeps the other usable")
    func removingIdentityKeepsSharedKey() throws {
        let original = try importIdentity(ClientCertificateFixtures.legacy)
        let renewed = try importIdentity(ClientCertificateFixtures.renewed)

        #expect(store.identity(fingerprint: original.fingerprint) == original)

        let (originalAccount, originalURL) = try uniqueAccount()
        let (renewedAccount, renewedURL) = try uniqueAccount()

        try store.bind(original.fingerprint, account: originalAccount, serverURL: originalURL)
        try store.bind(renewed.fingerprint, account: renewedAccount, serverURL: renewedURL)
        store.accountRemoved(originalAccount)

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

    @Test("A challenge from the bound server gets the identity with its intermediate certificate")
    func resolvesWithIntermediate() throws {
        let identity = try importIdentity(ClientCertificateFixtures.legacy)
        let (account, serverURL) = try uniqueAccount()
        let serverChallenge = try challenge(for: serverURL)

        try store.bind(identity.fingerprint, account: account, serverURL: serverURL)

        let answer = store.resolve(serverChallenge, account: account)
        let intermediate = try #require(answer.credential?.certificates.first)
        let intermediateSubject = SecCertificateCopySubjectSummary(intermediate as! SecCertificate) as String?

        #expect(answer.disposition == .useCredential)
        #expect(answer.credential?.identity != nil)
        #expect(answer.credential?.certificates.count == 1)
        #expect(intermediateSubject == "Test Intermediate CA")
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
