// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import RealmSwift
import NextcloudKit

/// A team the user is in or invited to, in the order the sidebar shows it.
class TableTeam: Object {
    @Persisted var account = ""
    @Persisted var id = ""
    @Persisted var displayName = ""
    @Persisted var isInvitation = false
    @Persisted var order = 0
}

extension NCManageDatabase {

    // MARK: - Realm write

    /// Replaces the account's saved teams, so teams gone from the server are dropped too.
    func setTeamsAsync(account: String, teams: [NKTeam]) async {
        await core.performRealmWriteAsync { realm in
            realm.delete(realm.objects(TableTeam.self).filter("account == %@", account))

            for (order, team) in teams.enumerated() {
                let obj = TableTeam()
                obj.account = account
                obj.id = team.id
                obj.displayName = team.displayName
                obj.isInvitation = team.isInvitation
                obj.order = order

                realm.add(obj)
            }
        }
    }

    // MARK: - Realm read

    func getTeamsAsync(account: String) async -> [TableTeam] {
        await core.performRealmReadAsync { realm in
            realm.objects(TableTeam.self)
                .filter("account == %@", account)
                .sorted(byKeyPath: "order")
                .map { TableTeam(value: $0) }
        } ?? []
    }
}
