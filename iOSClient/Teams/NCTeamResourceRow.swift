// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

struct NCTeamResourceRow: View {
    let resource: NKTeamResource

    private var isTeamFolder: Bool {
        resource.provider.kind == .teamFolder
    }

    var body: some View {
        HStack(spacing: 12) {
            icon
                .frame(width: 28, height: 28)
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 2) {
                if isTeamFolder {
                    Text("_team_folder_")
                } else {
                    Text(resource.label)
                        .lineLimit(1)
                }

                Text(isTeamFolder ? resource.label : resource.provider.name)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private var icon: some View {
        switch resource.provider.kind {
        case .files:
            Image(systemName: "doc")
        case .teamFolder:
            Image(systemName: "folder.badge.person.crop")
        case .talk:
            Image("talk-template")
                .resizable()
                .scaledToFit()
                .padding(2)
        case .deck:
            Image(systemName: "rectangle.stack")
        case .collectives:
            Image(systemName: "book.closed")
        case nil:
            Image(systemName: "link")
        }
    }
}
