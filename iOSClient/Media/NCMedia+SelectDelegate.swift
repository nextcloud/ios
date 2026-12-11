// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit

extension NCMedia: NCSelectDelegate {
    func dismissSelect(serverUrl: String?, metadata: tableMetadata?, type: String, items: [Any], overwrite: Bool, copy: Bool, move: Bool, session: NCSession.Session, controller: NCMainTabBarController?) {
        guard let serverUrl else { return }

        Task {
            let home = utilityFileSystem.getHomeServer(session: session)
            await setMediaPath(serverUrl.replacingOccurrences(of: home, with: ""), account: session.account)
        }
    }

    /// Limits the timeline to a folder, given relative to the account's root, for example `/Photos`.
    func setMediaPath(_ mediaPath: String, account: String) async {
        await database.setAccountMediaPathAsync(mediaPath, account: account)

        imageCache.removeAll()

        await debouncerLoadDataSource.call {
            await self.loadDataSource()
        }

        searchNewMedia()
    }
}
