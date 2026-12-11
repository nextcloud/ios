// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import UIKit

/// Keeps the people, groups and public link an album is shared with, and saves each change
/// right away, as Nextcloud Photos on the web does.
@MainActor
final class AlbumSharingViewModel: ObservableObject {
    @Published private(set) var album: Album
    @Published private(set) var suggestions: [NKPhotoAlbumCollaborator] = []
    @Published private(set) var isSaving = false
    @Published var searchText = "" {
        didSet { scheduleSearch() }
    }

    let urlBase: String
    private let onUpdate: (Album) -> Void
    private var searchTask: Task<Void, Never>?
    private weak var windowScene: UIWindowScene?

    init(album: Album, windowScene: UIWindowScene?, onUpdate: @escaping (Album) -> Void) {
        self.album = album
        self.windowScene = windowScene
        self.onUpdate = onUpdate
        self.urlBase = NCSession.shared.getSession(account: album.account).urlBase
    }

    /// Users and groups, in the order the server lists them.
    var people: [NKPhotoAlbumCollaborator] {
        album.collaboratorList.filter { $0.kind != .link }
    }

    var publicLinkURL: URL? {
        guard let token = album.collaboratorList.first(where: { $0.kind == .link })?.id, !token.isEmpty else {
            return nil
        }
        return URL(string: "\(urlBase)/index.php/apps/photos/public/\(token)")
    }

    var hasPublicLink: Bool {
        album.collaboratorList.contains { $0.kind == .link }
    }

    func add(_ collaborator: NKPhotoAlbumCollaborator) {
        searchText = ""
        suggestions = []
        save(album.collaboratorList + [collaborator])
    }

    func remove(_ collaborator: NKPhotoAlbumCollaborator) {
        save(album.collaboratorList.filter { $0 != collaborator })
    }

    func setPublicLink(_ isOn: Bool) {
        guard isOn != hasPublicLink else { return }
        let others = album.collaboratorList.filter { $0.kind != .link }
        // The server creates the token for a link sent without one.
        save(isOn ? others + [.newPublicLink()] : others)
    }

    private func save(_ collaborators: [NKPhotoAlbumCollaborator]) {
        guard !isSaving else { return }
        isSaving = true
        let original = album
        Task {
            defer { isSaving = false }
            do {
                let updated = try await AlbumsManager.shared.updateCollaborators(collaborators, of: original)
                album = updated
                onUpdate(updated)
            } catch {
                let error = (error as? NKError) ?? NKError(error: error)
                await showErrorBanner(windowScene: windowScene, error: error)
            }
        }
    }

    private func scheduleSearch() {
        searchTask?.cancel()
        let text = searchText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else {
            suggestions = []
            return
        }
        let account = album.account
        searchTask = Task {
            // Waits for a pause in typing, so the server gets one request per word.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let result = await NextcloudKit.shared.searchShareesAsync(search: text, account: account)
            guard !Task.isCancelled, text == searchText.trimmingCharacters(in: .whitespaces) else { return }
            let current = Set(people.map { "\($0.kind.rawValue):\($0.id)" })
            suggestions = (result.sharees ?? []).compactMap { sharee in
                guard let kind = NKPhotoAlbumCollaborator.Kind(rawValue: sharee.shareType),
                      kind != .link,
                      !current.contains("\(kind.rawValue):\(sharee.shareWith)") else {
                    return nil
                }
                return NKPhotoAlbumCollaborator(id: sharee.shareWith, label: sharee.label, kind: kind)
            }
        }
    }
}
