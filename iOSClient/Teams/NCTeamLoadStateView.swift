// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Shows progress, an error with retry, or the loaded items; an empty message only when `emptyTitle` is set.
struct NCTeamLoadStateView<Item, Content: View>: View {
    let state: NCTeamLoadState<Item>
    var emptyTitle: LocalizedStringKey?
    var emptySystemImage = ""
    let retry: () async -> Void
    @ViewBuilder let content: ([Item]) -> Content

    var body: some View {
        switch state {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            ContentUnavailableView {
                Label(message, systemImage: "exclamationmark.triangle")
            } actions: {
                Button("_retry_") {
                    Task {
                        await retry()
                    }
                }
            }

        case .loaded(let items):
            if let emptyTitle, items.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: emptySystemImage)
            } else {
                content(items)
            }
        }
    }
}
