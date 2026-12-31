// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Combine
import NextcloudKit
import UIKit

class AlbumDetailsViewModel: ObservableObject {
    private weak var controller: NCMainTabBarController?
    private var album: Album
    private let navigator: AlbumsNavigator

    @Published var account: String
    @Published private(set) var screenTitle: String
    /// Shared albums can only be left: renaming and deleting belong to the owner.
    var isShared: Bool { album.isShared }
    /// Places are filled by the server from the photos' location: they cannot be edited.
    var isPlace: Bool { album.collection == .places }
    /// Names a place to the list of places, which leaves it out once its last photo is deleted.
    var emptiedKey: String? { isPlace ? "place-\(album.id)" : nil }
    @Published private(set) var photos: [AlbumPhoto] = []
    @Published private(set) var isLoading: Bool = false
    private var loadGeneration = 0
    @Published private(set) var hasCachedPhotos: Bool = false
    @Published private(set) var errorMessage: String?
    @Published var isLoadingPopupVisible: Bool = false
    @Published var isDeleteAlbumPopupVisible: Bool = false
    @Published var isRenameAlbumPopupVisible: Bool = false
    @Published var newAlbumName: String = ""
    @Published private(set) var newAlbumNameError: String?
    @Published var isPhotoSelectionSheetVisible: Bool = false
    @Published var isSharingSheetVisible: Bool = false

    @MainActor
    private var windowScene: UIWindowScene? {
        SceneManager.shared.getWindowScene(controller: controller)
    }

    private var cancellables: Set<AnyCancellable> = []

    init(controller: NCMainTabBarController, album: Album, navigator: AlbumsNavigator) {
        self.account = controller.account
        self.controller = controller
        self.album = album
        self.navigator = navigator
        self.screenTitle = album.displayName
        registerPublishers()
        loadAlbumPhotos()
    }

    // MARK: - Album name validation
    private func registerPublishers() {
        $newAlbumName
            .removeDuplicates()
            .sink { [weak self] name in
                guard let self = self else { return }
                self.newAlbumNameError = AlbumsManager.albumNameError(name)
            }
            .store(in: &cancellables)
    }

    // MARK: - Popups
    // MARK: Delete Album
    func onDeleteAlbumIntent() {
        isDeleteAlbumPopupVisible = true
    }

    func onDeleteAlbumPopupCancel() {
        isDeleteAlbumPopupVisible = false
    }

    func onDeleteAlbumPopupConfirm() {
        isDeleteAlbumPopupVisible = false
        deleteAlbum()
    }

    // MARK: Rename Album
    func onRenameAlbumIntent() {
        isRenameAlbumPopupVisible = true
    }

    func onRenameAlbumPopupCancel() {
        newAlbumName = ""
        isRenameAlbumPopupVisible = false
    }

    func onRenameAlbumPopupConfirm() {
        if let error = AlbumsManager.albumNameError(newAlbumName) {
            newAlbumNameError = error
            return
        }

        isRenameAlbumPopupVisible = false
        renameAlbum()
    }

    // MARK: - APIs
    func onPulledToRefresh() {
        loadAlbumPhotos(force: true)
    }

    /// Whether the saved photos still match the album's photo count and last photo.
    static func photos(_ photos: [tableMetadata], match album: NKPhotoAlbum) -> Bool {
        guard let itemCount = album.itemCount, photos.count == itemCount else { return false }
        guard itemCount > 0 else { return true }
        guard let lastPhotoId = album.lastPhotoId else { return false }
        return photos.contains { $0.fileId == lastPhotoId }
    }

    private func loadAlbumPhotos(force: Bool = false) {
        // A newer load (after an edit or a pull to refresh) replaces a running one instead of being dropped.
        loadGeneration += 1
        let generation = loadGeneration
        let requestedAlbum = album
        let cached = NCManageDatabase.shared.getAlbumPhotos(album: requestedAlbum)
        if let cached {
            photos = cached.map { AlbumPhoto(metadata: $0) }
        }
        hasCachedPhotos = cached != nil
        // The server's list of albums or places tells how many photos there are and which is the last:
        // when the saved photos match both, nothing changed and the album need not be read again.
        // Only a list read since launch counts, not the album this screen was opened with: that can
        // come from the saved list before it is refreshed, or from before photos were added to it.
        let listed = MainActor.assumeIsolated { AlbumsManager.shared.listedAlbum(id: requestedAlbum.id) }
        if !force, let cached, let listed, Self.photos(cached, match: listed) {
            errorMessage = nil
            return
        }
        isLoading = true
        errorMessage = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if generation == self.loadGeneration {
                    self.isLoading = false
                }
            }
            do {
                let photos = try await AlbumsManager.shared.refreshAlbumPhotos(requestedAlbum)
                guard generation == self.loadGeneration,
                      self.account == requestedAlbum.account, self.album.id == requestedAlbum.id else { return }
                self.photos = photos
                self.hasCachedPhotos = true
            } catch is CancellationError {
                // A newer refresh or a successful edit superseded this response.
            } catch {
                guard generation == self.loadGeneration,
                      self.account == requestedAlbum.account, self.album.id == requestedAlbum.id else { return }
                if !self.hasCachedPhotos {
                    self.errorMessage = NSLocalizedString("_albums_photos_error_msg_", comment: "")
                }
            }
        }
    }

    func deleteAlbum() {
        guard !isLoadingPopupVisible else { return }
        isLoadingPopupVisible = true

        let deletedAlbum = album
        NextcloudKit.shared.deleteAlbum(albumName: deletedAlbum.name, account: account, collection: deletedAlbum.collection) { [weak self] result in
            Task { @MainActor [weak self] in
                self?.isLoadingPopupVisible = false
                switch result {
                case .success(let account):
                    AlbumsManager.shared.invalidatePhotoRequest(for: deletedAlbum)
                    NCManageDatabase.shared.deleteAlbum(deletedAlbum)
                    AlbumsManager.shared.syncAlbums(for: account)
                    self?.navigator.pop()
                case .failure(let error):
                    await showErrorBanner(windowScene: self?.windowScene, error: error, context: .delete(fileName: deletedAlbum.displayName))
                }
            }
        }
    }

    @MainActor
    func removePhoto(_ photo: AlbumPhoto) async {
        guard !isLoadingPopupVisible, photos.contains(where: { $0.id == photo.id }) else { return }
        isLoadingPopupVisible = true
        defer { isLoadingPopupVisible = false }

        let error = await deletePhotoFromAlbum(photo)
        guard error == .success else {
            await showErrorBanner(windowScene: windowScene, error: error)
            return
        }

        photos.removeAll { $0.id == photo.id }
        persistPhotosAfterRemoval()
        AlbumsManager.shared.syncAlbums(for: account)
    }

    @MainActor
    private func persistPhotosAfterRemoval() {
        AlbumsManager.shared.invalidatePhotoRequest(for: album)
        NCManageDatabase.shared.replaceAlbumPhotos(photos.map(\.metadata), album: album)
    }

    private func deletePhotoFromAlbum(_ photo: AlbumPhoto) async -> NKError {
        do {
            // The album's DAV filename can differ from the original metadata filename.
            // Resolve it when deleting instead of persisting a second photo representation.
            let files: [NKFile] = try await withCheckedThrowingContinuation { continuation in
                NextcloudKit.shared.fetchAlbumPhotos(for: album.name, account: account, collection: album.collection) { result in
                    continuation.resume(with: result)
                }
            }
            guard let membership = files.first(where: {
                !$0.directory && $0.account == account && $0.fileId == photo.id
            }) else {
                return .success // Already removed from this album on the server.
            }
            try await NextcloudKit.shared.deletePhotoFromAlbumAsync(albumName: album.name, fileName: membership.fileName, account: account, collection: album.collection)
            return .success

        } catch let nkError as NKError {
            if nkError.errorCode == NCGlobal.shared.errorResourceNotFound {
                return .success
            }

            if nkError.errorCode == NCGlobal.shared.errorForbidden && photo.metadata.isLivePhotoVideo {
                return .success
            }

            return nkError

        } catch {
            return NKError(error: error)
        }
    }

    func renameAlbum() {
        guard !isLoadingPopupVisible else { return }
        isLoadingPopupVisible = true

        let name = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
        let originalAlbum = album
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isLoadingPopupVisible = false }
            do {
                let renamed = try await AlbumsManager.shared.renameAlbum(originalAlbum, to: name)
                self.album = renamed
                self.screenTitle = renamed.displayName
                self.newAlbumName = ""
                self.loadAlbumPhotos(force: true)
            } catch {
                self.isLoadingPopupVisible = false
                let error = (error as? NKError) ?? NKError(error: error)
                await showErrorBanner(windowScene: self.windowScene, error: error)
            }
        }
    }

    func onShareAlbumIntent() {
        isSharingSheetVisible = true
    }

    @MainActor
    func makeSharingViewModel() -> AlbumSharingViewModel {
        AlbumSharingViewModel(album: album, windowScene: windowScene) { [weak self] updated in
            self?.album = updated
        }
    }

    func onAddPhotosIntent() {
        isPhotoSelectionSheetVisible = true
    }

    func onPhotosSelected(selectedPhotos: [String]) {
        isPhotoSelectionSheetVisible = false

        if selectedPhotos.isEmpty {
            return
        }

        isLoadingPopupVisible = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let added = await AlbumsManager.shared.addPhotos(selectedPhotos, to: self.album, windowScene: self.windowScene)
            self.isLoadingPopupVisible = false
            guard added else { return }
            self.loadAlbumPhotos(force: true)
            AlbumsManager.shared.syncAlbums(for: self.account)
        }
    }
}
