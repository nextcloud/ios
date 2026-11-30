// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// Decides how the login reacts to a failed server status check.
enum NCLoginServerErrorClassifier {
    enum Resolution: Equatable {
        case untrustedCertificate(host: String)
        case insecureFallback(URL)
        case generic
    }

    private static let certificateErrorCodes = [
        NSURLErrorServerCertificateUntrusted,
        NSURLErrorServerCertificateHasBadDate,
        NSURLErrorServerCertificateHasUnknownRoot,
        NSURLErrorServerCertificateNotYetValid
    ]

    /// The host name does not exist, which plain http can't change.
    private static let unknownHostErrorCodes = [
        NSURLErrorCannotFindHost,
        NSURLErrorDNSLookupFailed
    ]

    /// The server wants a client certificate, which plain http can't provide.
    private static let clientCertificateErrorCodes = [
        NSURLErrorClientCertificateRequired,
        NSURLErrorClientCertificateRejected
    ]

    /// The pages nginx answers with HTTP 400 when a client certificate is missing or invalid.
    private static let nginxClientCertificateMessages = [
        "No required SSL certificate was sent",
        "The SSL certificate error"
    ]

    /// - Parameter didRequestClientCertificate: Whether a host asked for a client certificate, so plain http won't fix its other errors either, such as HTTP 400 from nginx.
    static func classify(_ error: NKError, serverURL: URL, didRequestClientCertificate: (String) -> Bool = { _ in false }) -> Resolution {
        if certificateErrorCodes.contains(error.errorCode), let host = serverURL.host {
            return .untrustedCertificate(host: host)
        }

        // Other failed https attempts may fall back to plain http, unless there is no network, no such host or a client certificate is needed.
        guard error.kind != .cancelled,
              error.kind != .offline,
              !unknownHostErrorCodes.contains(error.errorCode),
              !error.isClientCertificateError,
              !isClientCertificateFailure(error, serverURL: serverURL, didRequestClientCertificate: didRequestClientCertificate),
              serverURL.scheme?.lowercased() == "https",
              var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) else {
            return .generic
        }

        components.scheme = "http"

        guard let httpURL = components.url else { return .generic }

        return .insecureFallback(httpURL)
    }

    private static func isClientCertificateFailure(_ error: NKError, serverURL: URL, didRequestClientCertificate: (String) -> Bool) -> Bool {
        if clientCertificateErrorCodes.contains(error.errorCode) {
            return true
        }

        if error.errorCode == 400,
           let responseData = error.responseData,
           let body = String(data: responseData, encoding: .utf8),
           nginxClientCertificateMessages.contains(where: { body.contains($0) }) {
            return true
        }

        // After a redirect, a failed handshake names the host it was redirected to.
        let failingHost = (error.error as? URLError)?.failingURL?.host

        return [serverURL.host, failingHost].compactMap { $0 }.contains(where: didRequestClientCertificate)
    }
}
