// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

/// Runs the suites nested here one test at a time, as they share the test host's real keychain and `removeAll()` would break a parallel test.
@Suite("Client identities in the keychain", .serialized)
struct NCClientIdentityKeychainTests {
    /// Deletes the fixture identities with every binding to them, also ones an interrupted run left behind.
    static func removeFixtures() {
        try? NCClientIdentity.store.remove(fingerprint: ClientCertificateFixtures.fingerprint)
        try? NCClientIdentity.store.remove(fingerprint: ClientCertificateFixtures.renewedFingerprint)
    }
}
