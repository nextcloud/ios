// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Security

/// Decides whether to trust a server certificate, without prompting or saving anything.
enum NCServerTrust {
    /// Trusted by the system, or the server's own certificate is the one the user trusted for the host, saved as `<host>.der` in `directory`.
    static func status(of trust: SecTrust, host: String, directory: String) -> NCServerCertificateTrustStatus {
        if SecTrustEvaluateWithError(trust, nil) {
            return .systemTrusted
        }

        let savedURL = URL(fileURLWithPath: directory).appendingPathComponent("\(host).der")

        guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              let saved = try? Data(contentsOf: savedURL),
              saved == SecCertificateCopyData(leaf) as Data else {
            return .untrusted
        }

        return .userTrusted
    }
}
