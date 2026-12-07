// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamInvitationRow: View {
    let team: NKTeam
    let session: NCSession.Session
    let isResponding: Bool
    let respond: (_ accept: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NCTeamRow(team: team, session: session)

            HStack {
                Button("_teams_invitation_accept_") {
                    respond(true)
                }
                .buttonStyle(.borderedProminent)

                Button("_teams_invitation_decline_") {
                    respond(false)
                }
                .buttonStyle(.bordered)

                if isResponding {
                    ProgressView()
                        .padding(.leading, 4)
                }
            }
            .disabled(isResponding)
        }
        .padding(.vertical, 4)
    }
}
