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
    /// Shows the photos in the order they are given in, the first as the cover, instead of by file name.
    private let keepsPhotoOrder: Bool
    private let header: AnyView?

    @State private var photoToRemove: AlbumPhoto?
    @State private var openingPhoto: AlbumPhoto?
    @State private var isOpeningFromCover = false
    /// Where the visible photos sit in the window, by photo id, for the viewer to zoom out of and back
    /// into. Never read in `body`, so that scrolling does not redraw the grid.
    @State private var cellFrames: [String: CGRect] = [:]
    @State private var coverFrame: CGRect?

    init(
        controller: NCMainTabBarController,
        photos: [AlbumPhoto],
        albumTitle: String,
        onRemovePhoto: ((AlbumPhoto) -> Void)?,
        showsMapInViewer: Bool = false,
        keepsPhotoOrder: Bool = false,
        header: AnyView? = nil
    ) {
        self.controller = controller
        self.photos = photos
        self.albumTitle = albumTitle
        self.onRemovePhoto = onRemovePhoto
        self.showsMapInViewer = showsMapInViewer
        self.keepsPhotoOrder = keepsPhotoOrder
        self.header = header
    }

    private func columns(for width: CGFloat) -> [GridItem] {
        let count = width >= 600 ? 4 : 3
        return Array(repeating: GridItem(.flexible(), spacing: 1), count: count)
    }

    private var sortedPhotos: [AlbumPhoto] {
        guard !keepsPhotoOrder else { return photos }
        return photos.sorted { lhs, rhs in
            lhs.metadata.fileNameView.localizedCaseInsensitiveCompare(rhs.metadata.fileNameView) == .orderedAscending
        }
    }

    private var coverPhoto: AlbumPhoto? {
        guard !keepsPhotoOrder else { return photos.first(where: \.metadata.hasPreview) }
        return photos.filter(\.metadata.hasPreview).max {
            if $0.metadata.date != $1.metadata.date {
                return $0.metadata.date.compare($1.metadata.date as Date) == .orderedAscending
            }
            return $0.id < $1.id
        }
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
                                            photos.count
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
        .task(id: openingPhoto?.id) {
            guard let photo = openingPhoto else { return }
            await openPhotoViewer(photo: photo)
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
