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

    @State private var folders: [NKPhotoFolderItem] = []
    @State private var photos: [AlbumPhoto] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// Gathers the deletions the server confirms while the screen is open, as Media and Files do:
    /// the list is read again after a moment, or at once when a whole pass of the queue is done.
    @State private var reloadDebouncer = NCDebouncer(maxEventCount: NCBrandOptions.shared.numMaximumProcess * 4)
    @State private var transferDelegate: NCMediaViewerTransferDelegate?

    init(controller: NCMainTabBarController,
         path: String,
         shared: Bool,
         title: String,
         onFolderClicked: @escaping (NKPhotoFolderItem) -> Void) {
        self.controller = controller
        self.path = path
        self.shared = shared
        self.title = title
        self.onFolderClicked = onFolderClicked
    }

    var body: some View {
        content
            // On every appearance, not once: back from a subfolder, some of its photos may have been deleted.
            .onAppear { Task { await load() } }
            // A deletion is queued: when the screen reappears the server may not have done it yet.
            .task {
                // The dispatcher keeps its delegates weakly: the screen holds this one for as long as it is shown.
                let delegate = NCMediaViewerTransferDelegate(onDeletedOcId: { _ in Task { await reloadDebouncer.call { await load() } } }, onReloadDataSource: { })
                transferDelegate = delegate
                await NCNetworking.shared.transferDispatcher.addDelegate(delegate)
            }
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
                           emptiedKey: "folder-\(shared)-\(path)",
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
        // Decided here, not by the server: a deletion is queued, and offline it stays so.
        let emptied = await AlbumsManager.shared.emptiedKeys(account: controller.account)
        folders.removeAll { emptied.contains("folder-\(shared)-\($0.path)") }
        do {
            (folders, photos) = try await AlbumsManager.shared.fetchPhotoFolder(path, shared: shared, account: controller.account)
            folders.removeAll { emptied.contains("folder-\(shared)-\($0.path)") }
            errorMessage = nil
        } catch {
            // The server's own text is in English and technical: log it, show a translated message.
            nkLog(error: "Photo folder could not be loaded: \((error as? NKError)?.errorDescription ?? error.localizedDescription)")
            errorMessage = NSLocalizedString("_albums_photos_error_msg_", comment: "")
        }
    }
}
