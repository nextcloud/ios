// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Dhanesh
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Combine
import NextcloudKit

class AlbumsListViewModel: ObservableObject {
    private let account: String
    private(set) weak var controller: NCMainTabBarController?
    let navigator: AlbumsNavigator

    @Published private(set) var albums: [Album] = []
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var errorMessage: String?
    @Published var isLoadingPopupVisible: Bool = false
    @Published var isNewAlbumCreationPopupVisible: Bool = false
    @Published var newAlbumName: String = ""
    @Published private(set) var newAlbumNameError: String?
    @Published var isPhotoSelectionSheetVisible: Bool = false
    @Published var newlyCreatedAlbum: Album?

    @MainActor
    private var windowScene: UIWindowScene? {
        SceneManager.shared.getWindowScene(controller: controller)
    }

    private var cancellables: Set<AnyCancellable> = []
    private var isNavigatingToDetails: Bool = false
    private var didHandlePhotoSelectionResult: Bool = false

    init(controller: NCMainTabBarController, navigator: AlbumsNavigator = AlbumsNavigator()) {
        self.account = controller.account
        self.controller = controller
        self.navigator = navigator
        observeAlbums()
        registerPublishers()
    }

    // MARK: - Subscriptions
    private func observeAlbums() {
        AlbumsManager.shared.albumsPublisher(for: account)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                switch state {
                case .idle:
                    self?.isLoading = false
                case .loading:
                    self?.isLoading = true
                    self?.errorMessage = nil
                case .success(let albums):
                    self?.errorMessage = nil
                    self?.isLoading = false
                    self?.albums = albums
                case .failure:
                    self?.isLoading = false
                    self?.errorMessage = NSLocalizedString("_albums_list_error_msg_", comment: "")
                }
            }
            .store(in: &cancellables)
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

    // MARK: - Events
    func onAlbumClicked(_ album: Album) {
        guard !isNavigatingToDetails else { return }
        isNavigatingToDetails = true
        DispatchQueue.main.async { [weak self] in
            self?.navigator.push(.albumDetails(album: album))
            self?.isNavigatingToDetails = false
        }
    }

    // MARK: - Album name popup
    func onNewAlbumClick() {
        // Reset any previous error and open the popup with a clean state
        newAlbumNameError = nil
        isNewAlbumCreationPopupVisible = true
    }

    func onNewAlbumPopupCancel() {
        // Clear input and error when cancelling
        newAlbumName = ""
        newAlbumNameError = nil
        isNewAlbumCreationPopupVisible = false
    }

    func onNewAlbumPopupCreate() {
        // Prevent double submission while a request is in-flight
        guard !isLoadingPopupVisible else { return }

        // Trim and validate before proceeding (defensive for iOS 17 timing)
        let trimmedName = newAlbumName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let error = AlbumsManager.albumNameError(trimmedName) {
            newAlbumNameError = error
            return
        }

        // Capture the valid name, then reset UI state deterministically
        let nameToCreate = trimmedName

        // Dismiss the popup and clear the field AFTER we've captured the value
        isNewAlbumCreationPopupVisible = false
        newAlbumName = ""
        newAlbumNameError = nil

        // Kick off creation with a clean state
        createNewAlbum(for: nameToCreate)
    }

    // MARK: - APIs
    func onPulledToRefresh() {
        AlbumsManager.shared.syncAlbums(for: self.account)
    }

    private func createNewAlbum(for name: String) {
        guard !isLoadingPopupVisible else { return }
        isLoadingPopupVisible = true

        NextcloudKit.shared.createNewAlbum(for: account, albumName: name) { [weak self] result in
            self?.isLoadingPopupVisible = false
            switch result {
            case .success(let account):
                Task { @MainActor [weak self] in
                    do {
                        let resultAlbums = try await AlbumsManager.shared.refreshAlbums(for: account)
                        if let newAlbum = resultAlbums.first(where: { $0.name == name }) {
                            self?.newlyCreatedAlbum = newAlbum
                            self?.didHandlePhotoSelectionResult = false
                            self?.isPhotoSelectionSheetVisible = true
                        }
                    } catch where !(error is CancellationError) {
                        // The album exists and shows up on the next refresh; picking its photos needs the list.
                        await showErrorBanner(windowScene: self?.windowScene, error: (error as? NKError) ?? NKError(error: error))
                    } catch {}
                }
            case .failure(let error):
                Task {
                    await showErrorBanner(windowScene: self?.windowScene, error: error)
                }
            }
        }
    }

    func onPhotosSelected(selectedPhotos: [String]) {
        // Closing the sheet also invokes this method through `onDismiss`.
        // Handle either the toolbar action or the dismissal, never both.
        guard !didHandlePhotoSelectionResult else { return }
        didHandlePhotoSelectionResult = true
        isPhotoSelectionSheetVisible = false

        guard let album = newlyCreatedAlbum else { return }

        if selectedPhotos.isEmpty {
            onAlbumClicked(album)
            return
        }

        // Navigate only once, after the final sync, to avoid iOS 17 navigation race conditions.
        Task { @MainActor [weak self] in
            guard let self else { return }
            if await AlbumsManager.shared.addPhotos(selectedPhotos, to: album, windowScene: self.windowScene) {
                // Open the album even if the list fails: it reads its photos itself after the add.
                _ = try? await AlbumsManager.shared.refreshAlbums(for: self.account)
            }
            self.onAlbumClicked(album)
        }
    }
}
