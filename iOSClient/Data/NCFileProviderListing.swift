// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Benjamin Eberhardt
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// One depth-one DAV listing. Offsets and totals include the folder itself and hidden items.
struct NCFileProviderListing {
    let account: String
    let url: String
    private(set) var folder: tableMetadata?
    private(set) var children: [tableMetadata] = []
    private(set) var token: String?
    private var total: Int?
    private var failed = false
    private var identifiers = Set<String>()

    init(account: String, url: String) {
        self.account = account
        self.url = url
    }

    var offset: Int { identifiers.count }
    var complete: Bool { !failed && folder != nil && offset == total }

    mutating func append(folder: tableMetadata, children: [tableMetadata], paginated: Bool, token: String?, total: String?) -> Bool {
        guard !complete, !failed else { return false }
        failed = true
        if self.folder == nil {
            let root = folder.fileName == NextcloudKit.shared.nkCommonInstance.rootFileName
            guard folder.account == account, folder.directory, !folder.e2eEncrypted, !folder.ocId.isEmpty,
                  (root ? folder.serverUrl : folder.serverUrlFileName) == url else { return false }
            if paginated {
                guard let token, !token.isEmpty, let total, let count = Int(total), count > 0 else { return false }
                self.token = token
                self.total = count
            } else {
                // A missing pagination flag must not turn a partial response into a complete one.
                guard total == nil, token == nil else { return false }
                self.total = children.count + 1
            }
            self.folder = folder
            identifiers.insert(folder.ocId)
        } else {
            // Cached pages omit the token and total. A new token means a different snapshot.
            guard paginated, token == nil || token == self.token, total == nil || total.flatMap(Int.init) == self.total,
                  folder.ocId.isEmpty, !children.isEmpty else { return false }
        }
        for item in children {
            guard item.account == account, item.serverUrl == url, !item.ocId.isEmpty, !item.fileName.isEmpty,
                  identifiers.insert(item.ocId).inserted else { return false }
        }
        guard let expected = self.total, offset <= expected else { return false }
        self.children.append(contentsOf: children)
        failed = false
        return true
    }
}
