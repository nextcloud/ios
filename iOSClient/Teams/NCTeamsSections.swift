// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit

/// Teams split into pending invitations and the teams the user belongs to.
struct NCTeamsSections: Equatable {
    let invitations: [NKTeam]
    let myTeams: [NKTeam]

    var isEmpty: Bool {
        invitations.isEmpty && myTeams.isEmpty
    }

    /// Drops teams the user is not part of.
    init(teams: [NKTeam]) {
        let joined = teams.filter { $0.initiator != nil }

        invitations = joined.filter(\.isInvitation)
        myTeams = joined.filter { !$0.isInvitation }
    }

    private init(invitations: [NKTeam], myTeams: [NKTeam]) {
        self.invitations = invitations
        self.myTeams = myTeams
    }

    func filtered(by query: String) -> NCTeamsSections {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !query.isEmpty else { return self }

        let matches: (NKTeam) -> Bool = { $0.displayName.localizedCaseInsensitiveContains(query) }

        return NCTeamsSections(invitations: invitations.filter(matches), myTeams: myTeams.filter(matches))
    }
}
