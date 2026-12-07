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

    static func displayName(of member: NKTeamMember) -> String {
        member.displayName.isEmpty ? member.userId ?? "" : member.displayName
    }
}
