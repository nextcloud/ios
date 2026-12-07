// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import Testing
@testable import Nextcloud

@Suite("Login server error classification")
struct NCLoginServerErrorClassifierTests {
    private let httpsURL = URL(string: "https://cloud.example.com:8443/nextcloud/")!

    @Test("Certificate errors ask to trust the certificate", arguments: [
        NSURLErrorServerCertificateUntrusted,
        NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid
    ])
    func untrustedCertificate(errorCode: Int) {
        let resolution = NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL)

        #expect(resolution == .untrustedCertificate(host: "cloud.example.com"))
    }

    @Test("A client certificate error never asks to trust the server certificate", arguments: [
        NSURLErrorServerCertificateUntrusted,
        NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid
    ])
    func clientCertificateErrorWithUntrustedCode(errorCode: Int) {
        let resolution = NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode, kind: .clientCertificateRequired), serverURL: httpsURL)

        #expect(resolution == .clientCertificate)
    }

    @Test("Other https failures offer http with the same port and path", arguments: [NSURLErrorCannotConnectToHost, NSURLErrorSecureConnectionFailed, 400, 404])
    func insecureFallback(errorCode: Int) {
        let resolution = NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL, presentsCertificate: { _ in false })

        #expect(resolution == .insecureFallback(URL(string: "http://cloud.example.com:8443/nextcloud/")!))
    }

    @Test("A failure after a client certificate was presented is shown, as http can't help", arguments: [NSURLErrorCannotConnectToHost, NSURLErrorSecureConnectionFailed, NSURLErrorNetworkConnectionLost, 400])
    func failureWithPresentedCertificate(errorCode: Int) {
        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL, presentsCertificate: { _ in true }) == .generic)
    }

    @Test("The host that failed decides whether a client certificate was presented, as after a redirect")
    func failingHostAfterRedirect() throws {
        let loginURL = try #require(URL(string: "https://login.example.com/flow"))
        let error = NKError(nsError: NSError(domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed, userInfo: [NSURLErrorFailingURLErrorKey: loginURL]))

        #expect(NCLoginServerErrorClassifier.classify(error, serverURL: httpsURL, presentsCertificate: { $0.host == loginURL.host }) == .generic)
        #expect(NCLoginServerErrorClassifier.classify(error, serverURL: httpsURL, presentsCertificate: { $0.host == httpsURL.host }) == .insecureFallback(URL(string: "http://cloud.example.com:8443/nextcloud/")!))
    }

    @Test("No network, an unknown host or a cancellation is shown, as http can't help", arguments: [NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCancelled])
    func unreachable(errorCode: Int) {
        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL) == .generic)
    }

    @Test("A refused https request is shown, as http can't help, e.g. a proxy that wants a client certificate")
    func forbidden() {
        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: 403, kind: .forbidden), serverURL: httpsURL) == .generic)
    }

    @Test("A required or rejected client certificate is left to the import, as http can't help", arguments: [NSURLErrorClientCertificateRequired, NSURLErrorClientCertificateRejected])
    func clientCertificateErrorCode(errorCode: Int) {
        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL) == .clientCertificate)
    }

    @Test("A 403 that CFNetwork reports as a missing client certificate is shown")
    func clientCertificateErrorCodeAsForbidden() {
        let error = NKError(errorCode: NSURLErrorClientCertificateRequired, kind: .forbidden)

        #expect(NCLoginServerErrorClassifier.classify(error, serverURL: httpsURL) == .generic)
    }

    @Test("Other failures NextcloudKit attributes to the client certificate are left to the import", arguments: [NSURLErrorSecureConnectionFailed, NSURLErrorNetworkConnectionLost, 400])
    func clientCertificateErrorKind(errorCode: Int) {
        for kind in [NKError.Kind.clientCertificateRequired, .clientCertificateRejected] {
            #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode, kind: kind), serverURL: httpsURL) == .clientCertificate)
        }
    }

    @Test("Failures over http are shown")
    func httpFailure() {
        let httpURL = URL(string: "http://cloud.example.com/")!

        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: NSURLErrorCannotConnectToHost), serverURL: httpURL) == .generic)
    }
}
