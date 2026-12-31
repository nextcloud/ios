// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import CoreLocation
import NextcloudKit

struct PhotosGridView: View {
    private unowned let controller: NCMainTabBarController

    let photos: [AlbumPhoto]
    let albumTitle: String
    /// nil when photos cannot be removed, as in a place.
    let onRemovePhoto: ((AlbumPhoto) -> Void)?
    /// A place: the viewer then shows its photos on a map when it has the room.
    let showsMapInViewer: Bool
    /// Shown between the cover and the photos, as the subfolders of a folder.
    /// The date Media is sorted by, taken or last modified: the photos and the cover follow it.
    private let dateSort: NCMediaNetwork.DateSort
    private let header: AnyView?

    @State private var photoToRemove: AlbumPhoto?
    /// The photo a long press is about to delete, while the confirmation is shown.
    @State private var photoToDelete: AlbumPhoto?
    @State private var deleteError: String?
    @State private var openingPhoto: AlbumPhoto?
    @State private var isOpeningFromCover = false
    /// Where the visible photos sit in the window, by photo id, for the viewer to zoom out of and back
    /// into. Never read in `body`, so that scrolling does not redraw the grid.
    @State private var cellFrames: [String: CGRect] = [:]
    @State private var coverFrame: CGRect?
    /// The photos deleted while this grid is open, in the viewer or anywhere else: they are left out at once,
    /// as the screen that gave the photos reads them again only when it is opened.
    @State private var deletedOcIds: Set<String> = []
    @State private var transferDelegate: NCMediaViewerTransferDelegate?
    /// Called when the last photo was deleted, as in an album, which stays open to get new photos.
    /// nil closes the screen instead: a label, a tag or a place without photos no longer exists.
    private let onEmptied: (() -> Void)?
    /// Names what the grid shows to the list it was opened from, which leaves it out once it is emptied.
    private let emptiedKey: String?
    @Environment(\.dismiss) private var dismiss

    init(
        controller: NCMainTabBarController,
        photos: [AlbumPhoto],
        albumTitle: String,
        onRemovePhoto: ((AlbumPhoto) -> Void)?,
        showsMapInViewer: Bool = false,
        onEmptied: (() -> Void)? = nil,
        emptiedKey: String? = nil,
        header: AnyView? = nil
    ) {
        self.controller = controller
        self.photos = photos
        self.albumTitle = albumTitle
        self.onRemovePhoto = onRemovePhoto
        self.showsMapInViewer = showsMapInViewer
        self.onEmptied = onEmptied
        self.emptiedKey = emptiedKey
        self.dateSort = NCMediaNetwork.DateSort.chosen(account: controller.account)
        self.header = header
    }

    private func columns(for width: CGFloat) -> [GridItem] {
        let count = width >= 600 ? 4 : 3
        return Array(repeating: GridItem(.flexible(), spacing: 1), count: count)
    }

    /// The newest first, as the Media timeline.
    private var sortedPhotos: [AlbumPhoto] {
        photos.filter { !deletedOcIds.contains($0.metadata.ocId) }.sorted { lhs, rhs in
            let lhsDate = dateSort.date(for: lhs.metadata)
            let rhsDate = dateSort.date(for: rhs.metadata)
            return lhsDate != rhsDate ? lhsDate > rhsDate : lhs.id > rhs.id
        }
    }

    private var coverPhoto: AlbumPhoto? {
        sortedPhotos.first(where: \.metadata.hasPreview)
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 16) {
                    if let coverPhoto {
                        Button {
                            isOpeningFromCover = true
                            openingPhoto = coverPhoto
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                PhotoGridItemView(
                                    photo: coverPhoto,
                                    aspectRatio: 16.0 / 7.0,
                                    showsMediaTypeIcon: false
                                )
                                .id(coverPhoto.id)
                                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { coverFrame = $0 }

                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.7)],
                                    startPoint: .center,
                                    endPoint: .bottom
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(albumTitle)
                                        .font(.title2.bold())

                                    Text(
                                        String.localizedStringWithFormat(
                                            NSLocalizedString("_albums_photos_count_", comment: ""),
                                            sortedPhotos.count
                                        )
                                    )
                                        .font(.subheadline)
                                }
                                .foregroundStyle(.white)
                                .padding()
                            }
                        }
                        .disabled(openingPhoto != nil)
                        .buttonStyle(.plain)
                    }

                    header

                    LazyVGrid(columns: columns(for: geometry.size.width), spacing: 1) {
                        ForEach(sortedPhotos) { photo in
                            Button {
                                isOpeningFromCover = false
                                openingPhoto = photo
                            } label: {
                                PhotoGridItemView(photo: photo)
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { cellFrames[photo.id] = $0 }
                                    .onDisappear { cellFrames[photo.id] = nil }
                            }
                            .disabled(openingPhoto != nil)
                            .contextMenu {
                                // Without opening the viewer first, which is one step too many for a photo
                                // that is already known, as a copy among duplicates.
                                Button(role: .destructive) {
                                    photoToDelete = photo
                                } label: {
                                    Label(NSLocalizedString("_delete_file_", comment: ""), systemImage: "trash")
                                }
                                if onRemovePhoto != nil {
                                    Button(role: .destructive) {
                                        photoToRemove = photo
                                    } label: {
                                        Label(
                                            NSLocalizedString("_remove_from_album_", comment: ""),
                                            systemImage: "minus.circle"
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if openingPhoto != nil {
                ProgressView()
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .task {
            // The dispatcher keeps its delegates weakly: the grid holds this one for as long as it is shown.
            let delegate = NCMediaViewerTransferDelegate(onDeletedOcId: { deletedOcIds.insert($0) }, onReloadDataSource: { })
            transferDelegate = delegate
            await NCNetworking.shared.transferDispatcher.addDelegate(delegate)
        }
        .onChange(of: deletedOcIds) {
            // A folder left with subfolders alone still has something to show.
            guard sortedPhotos.isEmpty, header == nil else { return }
            if let emptiedKey {
                AlbumsManager.shared.markEmptied(emptiedKey, account: controller.account)
            }
            if let onEmptied {
                onEmptied()
            } else {
                dismiss()
            }
        }
        .task(id: openingPhoto?.id) {
            guard let photo = openingPhoto else { return }
            await openPhotoViewer(photo: photo)
        }
        .alert(NSLocalizedString("_delete_file_", comment: ""),
               isPresented: Binding(get: { photoToDelete != nil }, set: { if !$0 { photoToDelete = nil } }),
               presenting: photoToDelete) { photo in
            Button(NSLocalizedString("_delete_", comment: ""), role: .destructive) {
                Task { await delete(photo) }
            }
            Button(NSLocalizedString("_cancel_", comment: ""), role: .cancel) {}
        }
        .alert(NSLocalizedString("_error_", comment: ""),
               isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button(NSLocalizedString("_ok_", comment: ""), role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
        .alert(
            NSLocalizedString("_remove_from_album_", comment: ""),
            isPresented: Binding(
                get: { photoToRemove != nil },
                set: { if !$0 { photoToRemove = nil } }
            ),
            presenting: photoToRemove
        ) { photo in
            Button(NSLocalizedString("_remove_from_album_", comment: ""), role: .destructive) {
                onRemovePhoto?(photo)
            }
            Button(NSLocalizedString("_cancel_", comment: ""), role: .cancel) {}
        } message: { _ in
            Text(NSLocalizedString("_want_remove_from_album_", comment: ""))
        }
    }

    /// Deletes the file the way a selection of Media is deleted, and leaves the photo out at once.
    @MainActor
    private func delete(_ photo: AlbumPhoto) async {
        let error = await NCNetworking.shared.setStatusWaitDelete(metadatas: [photo.metadata])
        guard error == .success else {
            deleteError = NSLocalizedString(error.errorDescription, comment: "")
            return
        }
        deletedOcIds.insert(photo.metadata.ocId)
    }

    @MainActor
    private func openPhotoViewer(photo: AlbumPhoto) async {
        defer { openingPhoto = nil }
        let account = controller.account
        let database = NCManageDatabase.shared
        var selected = await database.getMetadataAsync(
            predicate: NSPredicate(format: "account == %@ AND fileId == %@", account, photo.id)
        )
        guard !Task.isCancelled else { return }

        if selected == nil {
            let result = await NextcloudKit.shared.getFileFromFileIdAsync(fileId: photo.id, account: account)
            guard !Task.isCancelled else { return }
            if result.error == .success, let file = result.file {
                let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)
                if metadata.account == account {
                    await database.addMetadataAsync(metadata)
                    selected = metadata
                }
            }
        }

        guard !Task.isCancelled else { return }
        guard let selected,
              let instanceId = NCUtility().splitOcId(selected.ocId).instanceId else {
            await showErrorBanner(
                windowScene: SceneManager.shared.getWindowScene(controller: controller),
                text: "_albums_photos_error_msg_"
            )
            return
        }

        // Album entries provide numeric file IDs. The selected file supplies the server's
        // instance suffix so the viewer can resolve every other file lazily by its ocId.
        let utility = NCUtility()
        let ocIds = sortedPhotos.map { albumPhoto in
            albumPhoto.id == photo.id
                ? selected.ocId
                : utility.paddedFileId(albumPhoto.id) + instanceId
        }
        // The photos of a place that know where they were taken.
        let mapPins = !showsMapInViewer ? [] : zip(ocIds, sortedPhotos).compactMap { ocId, albumPhoto -> (ocId: String, coordinate: CLLocationCoordinate2D)? in
            let coordinate = CLLocationCoordinate2D(latitude: albumPhoto.metadata.latitude, longitude: albumPhoto.metadata.longitude)
            guard coordinate.latitude != 0 || coordinate.longitude != 0, CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            return (ocId: ocId, coordinate: coordinate)
        }
        // The viewer asks by ocId where to zoom back into; the grid knows its photos by file id.
        let photoIds = Dictionary(zip(ocIds, sortedPhotos.map(\.id)), uniquingKeysWith: { first, _ in first })
        let openingFrame = isOpeningFromCover ? coverFrame : cellFrames[photo.id]
        let model = NCMediaViewerModel(
            currentMetadata: selected,
            ocIds: ocIds,
            account: account,
            loader: NCMediaViewerLoader()
        )
        NCMediaViewerPresenter.shared.show(
            model: model,
            viewerTransitionSource: viewerTransitionSource(photoId: photo.id, frame: openingFrame),
            from: controller.view,
            contextMenuController: controller,
            mapPins: mapPins,
            closingTransitionSourceProvider: { ocId in
                photoIds[ocId].flatMap { viewerTransitionSource(photoId: $0, frame: cellFrames[$0]) }
            }
        )
    }

    /// The photo at `frame` in the window, as the viewer zooms out of it and back into it.
    /// nil when it is off screen or has no saved preview: the viewer then fades.
    private func viewerTransitionSource(photoId: String, frame: CGRect?) -> NCMediaViewerTransitionSource? {
        guard let frame,
              let photo = photos.first(where: { $0.id == photoId }),
              let window = controller.view.window,
              window.bounds.intersects(frame) else {
            return nil
        }
        let metadata = photo.metadata
        guard let image = NCUtility().getImage(ocId: metadata.ocId, etag: metadata.etag, ext: NCGlobal.shared.previewExt512, userId: metadata.userId, urlBase: metadata.urlBase) else {
            return nil
        }
        return NCMediaViewerTransitionSource(image: image, sourceFrame: frame)
    }
}
