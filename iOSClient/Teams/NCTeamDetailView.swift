// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct NCTeamDetailView: View {
    @State private var model: NCTeamDetailModel

    init(model: NCTeamDetailModel) {
        _model = State(initialValue: model)
    }

    var body: some View {
        if model.isPending {
            ContentUnavailableView("_team_pending_approval_", systemImage: "hourglass")
        } else {
            VStack(spacing: 0) {
                Picker(selection: $model.selectedTab) {
                    Text("_team_tab_resources_")
                        .tag(NCTeamDetailTab.resources)

                    Text("_team_tab_members_")
                        .tag(NCTeamDetailTab.members)
                } label: {
                    EmptyView()
                }
                .pickerStyle(.segmented)
                .padding()

                switch model.selectedTab {
                case .resources:
                    NCTeamResourcesView(model: model)
                case .members:
                    NCTeamMembersView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task {
                await model.load()
            }
        }
    }
}
