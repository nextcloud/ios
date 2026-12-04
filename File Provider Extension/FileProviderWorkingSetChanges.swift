// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 zouxianxian
// SPDX-License-Identifier: GPL-3.0-or-later

import FileProvider
import Foundation

struct FileProviderWorkingSetChanges {
    // The extension's pending changes exist only for the lifetime of its process.
    private let launchIdentifier = UUID()

    func anchor(for account: String) -> NSFileProviderSyncAnchor {
        NSFileProviderSyncAnchor(Data("\(launchIdentifier.uuidString):\(account)".utf8))
    }
}
