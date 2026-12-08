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
        /// Left to the client certificate import of NextcloudKitUI, never to http or a trust prompt.
        case clientCertificate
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

    /// A failed client certificate handshake, which plain http can't fix; NextcloudKit reports -1206 after a certificate was sent as a 403.
    private static let clientCertificateErrorCodes = [
        NSURLErrorClientCertificateRequired,
        NSURLErrorClientCertificateRejected
    ]

    /// - Parameter presentsCertificate: Whether a client certificate is presented to the host of a URL.
    static func classify(_ error: NKError,
                         serverURL: URL,
                         presentsCertificate: (URL) -> Bool = { NCClientIdentity.store.identity(for: $0) != nil }) -> Resolution {
        if error.isClientCertificateError {
            return .clientCertificate
        }

        if certificateErrorCodes.contains(error.errorCode), let host = serverURL.host {
            return .untrustedCertificate(host: host)
        }

        // Other failed https attempts may fall back to plain http, unless there is no network, no such host, the server refused access or a client certificate is involved.
        guard error.kind != .cancelled,
              error.kind != .offline,
              error.kind != .forbidden,
              !unknownHostErrorCodes.contains(error.errorCode),
              !clientCertificateErrorCodes.contains(error.errorCode),
              serverURL.scheme?.lowercased() == "https",
              var components = URLComponents(url: serverURL, resolvingAgainstBaseURL: false) else {
            return .generic
        }

        // NextcloudKit reports a failed connection to a host that once accepted the presented certificate as a network failure, which http can't fix.
        guard !presentsCertificate((error.error as? URLError)?.failingURL ?? serverURL) else {
            return .generic
        }

        components.scheme = "http"

        guard let httpURL = components.url else { return .generic }

        return .insecureFallback(httpURL)
    }
}
