// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

///
/// Throwaway PKCS #12 files of "Test Client", a P-256 certificate issued by "Test Intermediate CA" under "Test Root CA", bundled with both CA certificates.
///
/// The password is "test". ``renewed`` re-signs the same private key with a new serial and validity.
///
enum ClientCertificateFixtures {
    static let password = "test"

    /// SHA-256 of the certificate in ``legacy``.
    static let fingerprint = "480eebc63da9feda95081a12a5962652ba8675156cdc48eead11998fdc76ae8c"

    /// 1 January 2126, when the certificate in ``legacy`` expires.
    static let notValidAfter = Date(timeIntervalSince1970: 4_922_899_200)

    /// Encrypted with RC2 and SHA-1 (`openssl pkcs12 -legacy`), which every supported iOS version reads.
    static var legacy: Data {
        data(legacyBase64)
    }

    /// The same key and subject as ``legacy``, in a certificate valid from 1 June 2026; legacy encryption.
    static var renewed: Data {
        data(renewedBase64)
    }

    private static func data(_ base64: String) -> Data {
        // swiftlint:disable:next force_unwrapping
        Data(base64Encoded: base64, options: .ignoreUnknownCharacters)!
    }

    private static let legacyBase64 = """
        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
        UAICCAA=
        """

    private static let renewedBase64 = """
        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
        dAICCAA=
        """
}
