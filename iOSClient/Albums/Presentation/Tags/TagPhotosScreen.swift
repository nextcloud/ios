// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// The photos and videos with a tag, shown with the album photo grid, read-only.
struct TagPhotosScreen: View {
    private unowned let controller: NCMainTabBarController
    let tag: NKTag

    @State private var photos: [AlbumPhoto] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    init(controller: NCMainTabBarController, tag: NKTag) {
        self.controller = controller
        self.tag = tag
    }

    var body: some View {
        content
            .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && photos.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_search_in_progress_", comment: ""))
                } icon: {
                    Image(systemName: "photo")
                        .foregroundStyle(.tint)
                }
            }
        } else if photos.isEmpty {
            GeometryReader { proxy in
                ScrollView {
                    ContentUnavailableView {
                        Label {
                            Text(errorMessage ?? NSLocalizedString("_tag_no_photos_", comment: ""))
                        } icon: {
                            Image(systemName: errorMessage == nil ? "tag" : "exclamationmark.triangle")
                                .foregroundStyle(.tint)
                        }
                    }
                    .frame(minHeight: proxy.size.height)
                }
                .refreshable { await load() }
            }
        } else {
            PhotosGridView(controller: controller, photos: photos, albumTitle: tag.name, onRemovePhoto: nil, emptiedKey: "tag-\(tag.id)")
                .refreshable { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            photos = try await AlbumsManager.shared.fetchTagPhotos(tag, account: controller.account)
            errorMessage = nil
        } catch {
            // The server's own text is in English and technical: log it, show a translated message.
            nkLog(error: "Tag photos could not be loaded: \((error as? NKError)?.errorDescription ?? error.localizedDescription)")
            errorMessage = NSLocalizedString("_albums_photos_error_msg_", comment: "")
        }
    }
}
