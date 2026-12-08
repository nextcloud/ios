// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit
import Testing
@testable import Nextcloud

/// Runs the suites nested here one test at a time, as `removeAll()` in the shared test store would break a parallel test.
@Suite("Client identities in the keychain", .serialized)
struct NCClientIdentityKeychainTests {
    /// A store in the real keychain whose items never touch the app's own certificates.
    static let store = NKClientIdentityStore(accessGroup: nil, namespace: "com.nextcloud.mtls.tests")

    /// Deletes the fixture identities with every binding to them, also ones an interrupted run left behind.
    static func removeFixtures() {
        try? store.remove(fingerprint: ClientCertificateFixtures.fingerprint)
        try? store.remove(fingerprint: ClientCertificateFixtures.renewedFingerprint)
    }
}
