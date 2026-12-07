// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamMemberRow: View {
    let member: NKTeamMember

    var body: some View {
        let access = NCTeamAccess(member: member)

        HStack(spacing: 12) {
            Image(systemName: member.type == .user ? "person.crop.circle" : "person.2.circle")
                .font(.title)
                .foregroundStyle(.secondary)
                .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(NCTeamMemberList.displayName(of: member))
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
