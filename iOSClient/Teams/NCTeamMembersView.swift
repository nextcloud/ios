// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamMembersView: View {
    let model: NCTeamDetailModel

    var body: some View {
        NCTeamLoadStateView(state: model.members,
                            emptyTitle: "_team_members_empty_",
                            emptySystemImage: "person.2",
                            retry: model.retryMembers) { members in
            List(members, id: \.singleId) { member in
                NCTeamMemberRow(member: member)
            }
            .refreshable {
                await model.loadMembers()
            }
        }
    }
}
