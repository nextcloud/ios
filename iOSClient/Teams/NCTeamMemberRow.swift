// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamMemberRow: View {
    let member: NKTeamMember
    let session: NCSession.Session

    var body: some View {
        let access = NCTeamAccess(member: member)
        let displayName = NCTeamMemberList.displayName(of: member)

        HStack(spacing: 12) {
            if member.type == .user, let userId = member.userId {
                NCTeamAvatarView(source: .user(id: userId), displayName: displayName, session: session)
            } else {
                Image(systemName: "person.2.circle")
                    .font(.title)
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 40)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .lineLimit(1)

                if access != .pending {
                    Text(access.title)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
