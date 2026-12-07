// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamRow: View {
    let team: NKTeam
    let session: NCSession.Session

    var body: some View {
        HStack(spacing: 12) {
            NCTeamAvatarView(source: .team(id: team.id), displayName: team.displayName, session: session)

            VStack(alignment: .leading, spacing: 2) {
                Text(team.displayName)
                    .lineLimit(1)

                Text(String.localizedStringWithFormat(NSLocalizedString("_teams_member_count_", comment: ""), team.population))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
