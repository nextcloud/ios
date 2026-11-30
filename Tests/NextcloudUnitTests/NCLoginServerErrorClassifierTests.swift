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

    @Test("An untrusted server certificate still asks to trust it when the server also asked for a client certificate", arguments: [
        NSURLErrorServerCertificateUntrusted,
        NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid
    ])
    func untrustedCertificateWithClientCertificateRequest(errorCode: Int) {
        let resolution = NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL) { _ in true }

        #expect(resolution == .untrustedCertificate(host: "cloud.example.com"))
    }

    @Test("Other https failures offer http with the same port and path", arguments: [NSURLErrorCannotConnectToHost, NSURLErrorSecureConnectionFailed, 400, 404])
    func insecureFallback(errorCode: Int) {
        let resolution = NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL)

        #expect(resolution == .insecureFallback(URL(string: "http://cloud.example.com:8443/nextcloud/")!))
    }

    @Test("No network, an unknown host or a cancellation is shown, as http can't help", arguments: [NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCancelled])
    func unreachable(errorCode: Int) {
        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL) == .generic)
    }

    @Test("A required or rejected client certificate is shown, as http can't help", arguments: [NSURLErrorClientCertificateRequired, NSURLErrorClientCertificateRejected])
    func clientCertificateError(errorCode: Int) {
        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL) == .generic)
    }

    @Test("Failures from a server that asked for a client certificate are shown", arguments: [NSURLErrorSecureConnectionFailed, 400])
    func clientCertificateRequested(errorCode: Int) {
        let resolution = NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode), serverURL: httpsURL) { $0 == "cloud.example.com" }

        #expect(resolution == .generic)
    }

    @Test("A failed handshake after a redirect to a server that asked for a client certificate is shown")
    func clientCertificateRequestedAfterRedirect() {
        let failingURL = URL(string: "https://login.example.com/status.php")!
        let underlyingError = NSError(domain: NSURLErrorDomain, code: NSURLErrorSecureConnectionFailed, userInfo: [NSURLErrorFailingURLErrorKey: failingURL])
        let error = NKError(nsError: underlyingError)

        let redirectedHostResolution = NCLoginServerErrorClassifier.classify(error, serverURL: httpsURL) { $0 == "login.example.com" }
        let otherHostResolution = NCLoginServerErrorClassifier.classify(error, serverURL: httpsURL) { $0 == "other.example.com" }

        #expect(redirectedHostResolution == .generic)
        #expect(otherHostResolution == .insecureFallback(URL(string: "http://cloud.example.com:8443/nextcloud/")!))
    }

    @Test("nginx's client certificate error page is shown, wherever the request was redirected to", arguments: ["No required SSL certificate was sent", "The SSL certificate error"])
    func nginxClientCertificatePage(message: String) {
        let page = "<html><head><title>400 \(message)</title></head><body><center><h1>400 Bad Request</h1></center><center>\(message)</center></body></html>"
        let error = NKError(errorCode: 400, responseData: Data(page.utf8))

        #expect(NCLoginServerErrorClassifier.classify(error, serverURL: httpsURL) == .generic)
    }

    @Test("Other failures NextcloudKit attributes to the client certificate are shown", arguments: [NSURLErrorSecureConnectionFailed, NSURLErrorNetworkConnectionLost, 400])
    func clientCertificateErrorKind(errorCode: Int) {
        for kind in [NKError.Kind.clientCertificateRequired, .clientCertificateRejected] {
            #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: errorCode, kind: kind), serverURL: httpsURL) == .generic)
        }
    }

    @Test("Failures over http are shown")
    func httpFailure() {
        let httpURL = URL(string: "http://cloud.example.com/")!

        #expect(NCLoginServerErrorClassifier.classify(NKError(errorCode: NSURLErrorCannotConnectToHost), serverURL: httpURL) == .generic)
    }
}
