// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamResourcesView: View {
    let model: NCTeamDetailModel

    var body: some View {
        NCTeamLoadStateView(state: model.resources,
                            emptyTitle: "_team_resources_empty_",
                            emptySystemImage: "tray",
                            retry: model.retryResources) { resources in
            List(resources, id: \.self) { resource in
                Button {
                    model.open(resource)
                } label: {
                    NCTeamResourceRow(resource: resource)
                }
                .foregroundStyle(.primary)
            }
            .refreshable {
                await model.loadResources()
            }
        }
    }
}
