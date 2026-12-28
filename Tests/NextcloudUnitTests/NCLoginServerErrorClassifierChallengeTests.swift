// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
@testable import NextcloudKit
import Testing
@testable import Nextcloud

extension NCClientIdentityKeychainTests {
    /// NextcloudKit tells client certificate failures apart by how this process answered the host's challenge.
    @Suite("Login errors after a client certificate challenge")
    final class ChallengedLoginErrors {
        private let store = NKClientIdentityStore.inMemory()

        /// The login's server, on another host than the one that fails, as after a redirect.
        private let serverURL = URL(string: "https://cloud.example.com/nextcloud/")!

        @Test("A failure after the challenges got no certificate is left to the import, also after a redirect", arguments: [
            NSURLErrorSecureConnectionFailed,
            NSURLErrorNetworkConnectionLost,
            NSURLErrorClientCertificateRejected,
            NSURLErrorClientCertificateRequired
        ])
        func failureWithoutCertificate(errorCode: Int) throws {
            let failingURL = try uniqueServerURL()
            let failingChallenge = try challenge(for: failingURL)

            // CFNetwork retries a dropped connection, so a server refusing the missing certificate is challenged again.
            _ = store.resolve(failingChallenge, account: nil)

            let answer = store.resolve(failingChallenge, account: nil)
            let error = urlError(errorCode, failingURL: failingURL)

            #expect(answer.disposition == .performDefaultHandling)
            #expect(error.kind == .clientCertificateRequired)
            #expect(classify(error, serverURL: serverURL) == .clientCertificate)
        }

        @Test("A rejected certificate is left to the import")
        func rejectedCertificate() throws {
            let failingURL = try presentCertificate()
            let error = urlError(NSURLErrorClientCertificateRejected, failingURL: failingURL)

            #expect(error.kind == .clientCertificateRejected)
            #expect(classify(error, serverURL: failingURL) == .clientCertificate)
        }

        @Test("A failed handshake after a certificate was presented is a rejection left to the import, also after a redirect", arguments: [
            NSURLErrorSecureConnectionFailed,
            NSURLErrorNetworkConnectionLost
        ])
        func failureAfterCertificate(errorCode: Int) throws {
            let failingURL = try presentCertificate()

            // CFNetwork retries a dropped connection, so a server refusing the certificate is challenged again.
            _ = store.resolve(try challenge(for: failingURL), account: nil)

            let error = urlError(errorCode, failingURL: failingURL)

            #expect(error.kind == .clientCertificateRejected)
            #expect(classify(error, serverURL: serverURL) == .clientCertificate)
        }

        @Test("A failed handshake with a host that accepted the certificate is shown without offering http, also after a redirect", arguments: [
            NSURLErrorSecureConnectionFailed,
            NSURLErrorNetworkConnectionLost
        ])
        func failureAfterAcceptedCertificate(errorCode: Int) throws {
            let failingURL = try presentCertificate()

            NKClientCertificateChallengeLog.shared.recordResponse(url: failingURL, statusCode: 200)

            let error = urlError(errorCode, failingURL: failingURL)

            #expect(!error.isClientCertificateError)
            #expect(classify(error, serverURL: serverURL) == .generic)
        }

        @Test("A 403 that CFNetwork reports as a missing certificate after one was sent is shown, without offering http")
        func forbiddenAfterCertificate() throws {
            let failingURL = try presentCertificate()
            let error = urlError(NSURLErrorClientCertificateRequired, failingURL: failingURL)

            #expect(error.kind == .forbidden)
            #expect(classify(error, serverURL: failingURL) == .generic)
            #expect(NCService.showsClientCertificateBanner(for: error, isServerStatus: true))
        }

        private func uniqueServerURL() throws -> URL {
            try #require(URL(string: "https://\(UUID().uuidString.lowercased()).example.com/nextcloud/status.php"))
        }

        private func challenge(for url: URL) throws -> URLAuthenticationChallenge {
            let host = try #require(url.host)

            return AuthenticationChallengeSenderStub.challenge(host: host, authenticationMethod: NSURLAuthenticationMethodClientCertificate)
        }

        /// Answers the challenge of a new server with the certificate a login imported for it.
        private func presentCertificate() throws -> URL {
            let url = try uniqueServerURL()
            let identity = try store.importPKCS12(ClientCertificateFixtures.legacy, password: ClientCertificateFixtures.password)
            let urlChallenge = try challenge(for: url)

            try store.setLoginAttempt(identity.fingerprint, hosts: [url])

            #expect(store.resolve(urlChallenge, account: nil).disposition == .useCredential)

            return url
        }

        private func classify(_ error: NKError, serverURL: URL) -> NCLoginServerErrorClassifier.Resolution {
            NCLoginServerErrorClassifier.classify(error, serverURL: serverURL, presentsCertificate: { self.store.identity(for: $0) != nil })
        }

        private func urlError(_ code: Int, failingURL: URL) -> NKError {
            NKError(nsError: NSError(domain: NSURLErrorDomain, code: code, userInfo: [NSURLErrorFailingURLErrorKey: failingURL]))
        }
    }
}
