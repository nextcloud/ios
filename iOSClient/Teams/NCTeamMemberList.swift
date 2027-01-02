// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

enum NCTeamMemberList {
    /// Groups, teams and other non-user members first, each part in server order.
    static func ordered(_ members: [NKTeamMember]) -> [NKTeamMember] {
        members.filter { $0.type != .user } + members.filter { $0.type == .user }
    }

    /// Matches the trimmed query against display name or user id, and the access when one is chosen.
    static func filtered(_ members: [NKTeamMember], query: String, access: NCTeamAccess?) -> [NKTeamMember] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)

        return members.filter { member in
            if let access, NCTeamAccess(member: member) != access {
                return false
            }

            guard !query.isEmpty else { return true }

            return member.displayName.localizedCaseInsensitiveContains(query) || (member.userId ?? "").localizedCaseInsensitiveContains(query)
        }
    }

    static func displayName(of member: NKTeamMember) -> String {
        member.displayName.isEmpty ? member.userId ?? "" : member.displayName
    }
}
