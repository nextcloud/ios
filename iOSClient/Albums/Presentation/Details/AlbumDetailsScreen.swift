// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct AlbumDetailsScreen: View {
    private unowned let controller: NCMainTabBarController
    @StateObject private var viewModel: AlbumDetailsViewModel

    init(controller: NCMainTabBarController, viewModel: AlbumDetailsViewModel) {
        self.controller = controller
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ZStack {
            content()
                .scrollBounceBehavior(.always, axes: .vertical)

            if viewModel.isLoadingPopupVisible {
                NCLoadingAlert()
            }
        }
        .sheet(
            isPresented: $viewModel.isPhotoSelectionSheetVisible
        ) {
            PhotoSelectionSheet(controller: controller, onPhotosSelected: viewModel.onPhotosSelected)
        }
        .sheet(isPresented: $viewModel.isSharingSheetVisible) {
            AlbumSharingSheet(viewModel: viewModel.makeSharingViewModel())
        }
        .inputAlbumNameAlert(
            isPresented: $viewModel.isRenameAlbumPopupVisible,
            albumName: $viewModel.newAlbumName,
            error: viewModel.newAlbumNameError,
            isForRenamingAlbum: true,
            onCreate: {
                viewModel.onRenameAlbumPopupConfirm()
            },
            onCancel: {
                viewModel.onRenameAlbumPopupCancel()
            }
        )
        .alert(
            NSLocalizedString(viewModel.isShared ? "_albums_leave_album_popup_title_" : "_albums_delete_album_popup_title_", comment: ""),
            isPresented: $viewModel.isDeleteAlbumPopupVisible,
            actions: {
                Button(
                    NSLocalizedString(viewModel.isShared ? "_albums_leave_album_btn_" : "_delete_", comment: ""),
                    role: .destructive,
                    action: viewModel.onDeleteAlbumPopupConfirm
                )
                Button(
                    NSLocalizedString("_cancel_", comment: ""),
                    role: .cancel,
                    action: viewModel.onDeleteAlbumPopupCancel
                )
            },
            message: {
                Text(NSLocalizedString(viewModel.isShared ? "_albums_leave_album_popup_desc_" : "_albums_delete_album_popup_desc_", comment: ""))
            }
        )
        .onAppear {
            // Force end selection mode so the tab bar remains visible on this screen
            NotificationCenter.default.post(name: Notification.Name("NCSelectionModeDidEnd"), object: nil)
        }
        .onDisappear {
            NotificationCenter.default.post(name: Notification.Name("NCSelectionModeDidEnd"), object: nil)
        }
        .onChange(of: viewModel.isPhotoSelectionSheetVisible) { _, isPresented in
            if isPresented == false {
                NotificationCenter.default.post(name: Notification.Name("NCSelectionModeDidEnd"), object: nil)
            }
        }
    }

    @ViewBuilder
    private func content() -> some View {
        if viewModel.isLoading && !viewModel.hasCachedPhotos {
            // The same message Media shows while it searches.
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_search_in_progress_", comment: ""))
                } icon: {
                    Image(systemName: viewModel.isPlace ? "mappin.and.ellipse" : "photo")
                        .foregroundStyle(.tint)
                }
            }
        } else if let error = viewModel.errorMessage {
            // Pull to refresh keeps working, so the scroll view spans the screen.
            GeometryReader { proxy in
                ScrollView {
                    ContentUnavailableView {
                        Label {
                            Text(error)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                                .foregroundStyle(.tint)
                        }
                    }
                    .frame(minHeight: proxy.size.height)
                }
            }
            .refreshable { viewModel.onPulledToRefresh() }
        } else if viewModel.photos.isEmpty {
            NoPhotosEmptyView(
                onAddPhotosIntent: handleAddPhotosIntent
            )
            .refreshable { viewModel.onPulledToRefresh() }
        } else {
            PhotosGridView(
                controller: controller,
                photos: viewModel.photos,
                albumTitle: viewModel.screenTitle,
                onRemovePhoto: viewModel.isPlace ? nil : { photo in
                    Task { @MainActor in
                        await viewModel.removePhoto(photo)
                    }
                }
            )
            .refreshable { viewModel.onPulledToRefresh() }
        }
    }

    private func handleAddPhotosIntent() {
        viewModel.onAddPhotosIntent()
    }
}
