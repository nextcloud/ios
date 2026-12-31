// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct NoPhotosEmptyView: View {
    let onAddPhotosIntent: () -> Void
    @Environment(\.localAccount) var localAccount: String

    var body: some View {
        // Pull to refresh needs a scroll view, also when there is nothing to scroll.
        ScrollView(.vertical) {
            NCEmptyStateView(NSLocalizedString("_albums_photos_empty_heading_", comment: ""),
                             systemImage: "photo.on.rectangle.angled",
                             description: NSLocalizedString("_albums_photos_empty_subheading_", comment: ""),
                             account: localAccount) {
                Button(action: onAddPhotosIntent) {
                    Label(NSLocalizedString("_albums_photos_add_photos_btn_", comment: ""), systemImage: "plus")
                }
                .tint(Color(NCBrandColor.shared.getElement(account: localAccount)))
            }
            .containerRelativeFrame(.vertical)
        }
    }
}

#if DEBUG
#Preview {
    NavigationView {
        NoPhotosEmptyView(
            onAddPhotosIntent: {}
        )
        .navigationTitle("Album")
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
