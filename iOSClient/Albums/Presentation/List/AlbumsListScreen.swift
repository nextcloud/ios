// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct AlbumsListScreen: View {
    private unowned let controller: NCMainTabBarController
    @StateObject private var viewModel: AlbumsListViewModel

    init(controller: NCMainTabBarController, viewModel: AlbumsListViewModel) {
        self.controller = controller
        self._viewModel = StateObject(wrappedValue: viewModel)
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
            isPresented: $viewModel.isPhotoSelectionSheetVisible,
            onDismiss: {
                viewModel.onPhotosSelected(selectedPhotos: [])
            }
        ) {
            PhotoSelectionSheet(
                controller: controller,
                onPhotosSelected: viewModel.onPhotosSelected
            )
        }
        .inputAlbumNameAlert(
            isPresented: $viewModel.isNewAlbumCreationPopupVisible,
            albumName: $viewModel.newAlbumName,
            error: viewModel.newAlbumNameError,
            onCreate: {
                viewModel.onNewAlbumPopupCreate()
            },
            onCancel: {
                viewModel.onNewAlbumPopupCancel()
            }
        )
    }

    @ViewBuilder
    private func content() -> some View {
        if viewModel.isLoading && viewModel.albums.isEmpty {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = viewModel.errorMessage {
            // Centered like the errors of the other Media and Albums screens.
            ScrollView(.vertical) {
                ContentUnavailableView {
                    Label {
                        Text(NSLocalizedString("_albums_", comment: ""))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.tint)
                    }
                } description: {
                    Text(error)
                }
                .containerRelativeFrame(.vertical)
            }
            .refreshable { viewModel.onPulledToRefresh() }
        } else if viewModel.albums.isEmpty {
            NoAlbumsEmptyView(onNewAlbumCreationIntent: viewModel.onNewAlbumClick)
                .refreshable { viewModel.onPulledToRefresh() }
        } else {
            AlbumsGridView(
                albums: viewModel.albums.sorted { (lhs: Album, rhs: Album) -> Bool in
                    let l = lhs.displayName
                    let r = rhs.displayName
                    return l.localizedCaseInsensitiveCompare(r) == .orderedAscending
                },
                onAlbumClicked: viewModel.onAlbumClicked
            )
            .refreshable { viewModel.onPulledToRefresh() }
        }
    }
}
