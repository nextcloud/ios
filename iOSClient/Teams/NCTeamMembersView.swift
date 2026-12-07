// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamMembersView: View {
    @Bindable var model: NCTeamDetailModel

    var body: some View {
        NCTeamLoadStateView(state: model.members,
                            emptyTitle: "_team_members_empty_",
                            emptySystemImage: "person.2",
                            retry: model.retryMembers) { members in
            let visibleMembers = NCTeamMemberList.filtered(members, query: model.memberQuery, access: model.memberAccessFilter)

            List {
                Section {
                    NCTeamsSearchField(text: $model.memberQuery, prompt: "_team_members_search_hint_")

                    NCTeamAccessFilterBar(selection: $model.memberAccessFilter)
                }
                .listRowSeparator(.hidden)

                ForEach(visibleMembers, id: \.singleId) { member in
                    NCTeamMemberRow(member: member, session: model.session)
                }
            }
            .overlay {
                if visibleMembers.isEmpty {
                    ContentUnavailableView("_team_members_search_no_results_", systemImage: "magnifyingglass")
                        .allowsHitTesting(false)
                }
            }
            .refreshable {
                await model.loadMembers()
            }
        }
        .safeAreaInset(edge: .bottom) {
            if model.isManager {
                Button {
                    model.isAddingMember = true
                } label: {
                    Label("_team_add_member_", systemImage: "person.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .padding()
            }
        }
        .sheet(isPresented: $model.isAddingMember) {
            NCTeamAddMemberView(model: NCTeamAddMemberModel(teamId: model.team.id, account: model.session.account, members: loadedMembers),
                                onAdded: model.loadMembers)
        }
    }

    private var loadedMembers: [NKTeamMember] {
        guard case .loaded(let members) = model.members else { return [] }

        return members
    }
}
