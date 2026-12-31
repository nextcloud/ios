// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct NoAlbumsEmptyView: View {
    let onNewAlbumCreationIntent: () -> Void
    @Environment(\.localAccount) var localAccount: String

    var body: some View {
        // Pull to refresh needs a scroll view, also when there is nothing to scroll.
        ScrollView(.vertical) {
            NCEmptyStateView(NSLocalizedString("_albums_list_empty_heading_", comment: ""),
                             systemImage: "photo.stack",
                             description: NSLocalizedString("_albums_list_empty_subheading_", comment: ""),
                             account: localAccount) {
                Button(action: onNewAlbumCreationIntent) {
                    Label(NSLocalizedString("_albums_list_empty_new_album_btn_", comment: ""), systemImage: "plus")
                }
                .tint(Color(NCBrandColor.shared.getElement(account: localAccount)))
            }
            .containerRelativeFrame(.vertical)
        }
    }
}

#if DEBUG
struct NoAlbumsEmptyView_Previews: PreviewProvider {
    static var previews: some View {
        NavigationStack {
            NoAlbumsEmptyView(
                onNewAlbumCreationIntent: {}
            )
            .navigationTitle("Albums")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif
