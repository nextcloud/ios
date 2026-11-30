// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// The client certificates shared by the app and its extensions.
enum NCClientIdentity {
    // A nil access group is the entitlements' first one, which every target shares.
    static let store = NKClientIdentityStore(accessGroup: nil, groupIdentifier: NCBrandOptions.shared.capabilitiesGroup)

    /// Sets up NextcloudKit so that every session answers client certificate challenges from ``store``.
    static func setupNextcloudKit(delegate: NextcloudKitDelegate? = nil) {
        NextcloudKit.shared.setup(groupIdentifier: NCBrandOptions.shared.capabilitiesGroup,
                                  delegate: delegate,
                                  clientIdentityStore: store)
    }
}
