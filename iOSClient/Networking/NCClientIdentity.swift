// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// The client certificates shared by the app and its extensions.
enum NCClientIdentity {
    // A nil access group is the entitlements' first one, which every target shares.
    static let store = NKClientIdentityStore(accessGroup: nil, groupIdentifier: NCBrandOptions.shared.capabilitiesGroup)

    /// Whether the account may upload through PhotoKit jobs, which can't present a client certificate.
    static func allowsPhotoKitUpload(account: String, urlBase: String, store: NKClientIdentityStore = NCClientIdentity.store) -> Bool {
        guard let url = URL(string: urlBase) else { return true }

        return store.identity(for: url, account: account) == nil
    }
}

extension NextcloudKit {
    /// Sets up NextcloudKit so that every session answers client certificate challenges from ``NCClientIdentity/store``.
    /// - Parameter clientCertificateDelegate: Only the app has one, extensions pass nil.
    func setupWithClientIdentity(delegate: NextcloudKitDelegate? = nil, clientCertificateDelegate: NKClientCertificateDelegate? = nil) {
        setup(groupIdentifier: NCBrandOptions.shared.capabilitiesGroup,
              delegate: delegate,
              clientIdentityStore: NCClientIdentity.store,
              clientCertificateDelegate: clientCertificateDelegate)
    }
}
