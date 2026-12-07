// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// A member's role, with pending members kept apart from the roles they may later get.
enum NCTeamAccess: CaseIterable {
    case pending
    case member
    case moderator
    case admin
    case owner

    init(member: NKTeamMember) {
        guard !member.isPending else {
            self = .pending
            return
        }

        switch member.role {
        case .member:
            self = .member
        case .moderator:
            self = .moderator
        case .admin:
            self = .admin
        case .owner:
            self = .owner
        }
    }

    var title: String {
        switch self {
        case .pending:
            return NSLocalizedString("_team_role_pending_", comment: "")
        case .member:
            return NSLocalizedString("_team_role_member_", comment: "")
        case .moderator:
            return NSLocalizedString("_team_role_moderator_", comment: "")
        case .admin:
            return NSLocalizedString("_team_role_admin_", comment: "")
        case .owner:
            return NSLocalizedString("_team_role_owner_", comment: "")
        }
    }
}
