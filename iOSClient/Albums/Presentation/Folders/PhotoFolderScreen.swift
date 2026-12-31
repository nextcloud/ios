// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// A folder as the Folders view of Nextcloud Photos on the web shows it: the subfolders that
/// hold photos or videos, then the folder's own photos and videos. It starts at the account's
/// root, whatever folder the Media timeline is limited to. With `shared` it lists only what
/// other users shared with the account, as the Shared with you view does.
struct PhotoFolderScreen: View {
    private unowned let controller: NCMainTabBarController
    let path: String
    let shared: Bool
    let title: String
    let onFolderClicked: (NKPhotoFolderItem) -> Void
    let onUseAsMediaFolder: (NKPhotoFolderItem) -> Void

    @State private var folders: [NKPhotoFolderItem] = []
    @State private var photos: [AlbumPhoto] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    init(controller: NCMainTabBarController,
         path: String,
         shared: Bool,
         title: String,
         onFolderClicked: @escaping (NKPhotoFolderItem) -> Void,
         onUseAsMediaFolder: @escaping (NKPhotoFolderItem) -> Void) {
        self.controller = controller
        self.path = path
        self.shared = shared
        self.title = title
        self.onFolderClicked = onFolderClicked
        self.onUseAsMediaFolder = onUseAsMediaFolder
    }

    var body: some View {
        content
            // On every appearance, not once: back from a subfolder, some of its photos may have been deleted.
            .onAppear { Task { await load() } }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && folders.isEmpty && photos.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_search_in_progress_", comment: ""))
                } icon: {
                    Image(systemName: "folder")
                        .foregroundStyle(.tint)
                }
            }
        } else if folders.isEmpty && photos.isEmpty {
            GeometryReader { proxy in
                ScrollView {
                    ContentUnavailableView {
                        Label {
                            Text(errorMessage ?? NSLocalizedString("_photo_folder_empty_", comment: ""))
                        } icon: {
                            Image(systemName: errorMessage == nil ? "folder" : "exclamationmark.triangle")
                                .foregroundStyle(.tint)
                        }
                    } description: {
                        if errorMessage == nil {
                            Text(NSLocalizedString("_photo_folder_empty_desc_", comment: ""))
                        }
                    }
                    .frame(minHeight: proxy.size.height)
                }
                .refreshable { await load() }
            }
        } else {
            PhotosGridView(controller: controller,
                           photos: photos,
                           albumTitle: title,
                           onRemovePhoto: nil,
                           header: folders.isEmpty ? nil : AnyView(folderGrid))
                .refreshable { await load() }
        }
    }

    private var folderGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
            ForEach(folders, id: \.fileId) { folder in
                Button {
                    onFolderClicked(folder)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        PhotoFolderGridItemView(folder: folder, shared: shared, account: controller.account)
                        Text(folder.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                    }
                }
                .contextMenu {
                    Button {
                        onUseAsMediaFolder(folder)
                    } label: {
                        Label(NSLocalizedString("_use_as_media_folder_", comment: ""), systemImage: "photo.on.rectangle")
                    }
                }
            }
        }
        .padding()
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        // A folder opened before shows its last listing at once, while it is read again.
        if folders.isEmpty, photos.isEmpty,
           let cached = await AlbumsManager.shared.cachedPhotoFolder(path, shared: shared, account: controller.account) {
            (folders, photos) = cached
        }
        do {
            (folders, photos) = try await AlbumsManager.shared.fetchPhotoFolder(path, shared: shared, account: controller.account)
            errorMessage = nil
        } catch {
            // The server's own text is in English and technical: log it, show a translated message.
            nkLog(error: "Photo folder could not be loaded: \((error as? NKError)?.errorDescription ?? error.localizedDescription)")
            errorMessage = NSLocalizedString("_albums_photos_error_msg_", comment: "")
        }
    }
}
