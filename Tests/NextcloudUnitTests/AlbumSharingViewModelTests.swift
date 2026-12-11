// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import NextcloudKit
import Testing
@testable import Nextcloud

@MainActor
@Suite("Album sharing")
struct AlbumSharingViewModelTests {
    private func makeViewModel(_ collaborators: [NKPhotoAlbumCollaborator]) -> AlbumSharingViewModel {
        let album = NKPhotoAlbum(account: "account", href: "/remote.php/dav/photos/alice/albums/Trip/", collaboratorList: collaborators)
        return AlbumSharingViewModel(album: album, windowScene: nil) { _ in }
    }

    @Test("People list users and groups, and the link becomes a Photos public URL")
    func peopleAndPublicLink() {
        let bob = NKPhotoAlbumCollaborator(id: "bob", label: "Bob", kind: .user)
        let family = NKPhotoAlbumCollaborator(id: "family", label: "family", kind: .group)
        let link = NKPhotoAlbumCollaborator(id: "token123", label: "Public link", kind: .link)
        let viewModel = makeViewModel([bob, link, family])

        #expect(viewModel.people == [bob, family])
        #expect(viewModel.hasPublicLink)
        #expect(viewModel.publicLinkURL?.absoluteString == "\(viewModel.urlBase)/index.php/apps/photos/public/token123")
    }

    @Test("An album shared with nobody has no people and no link")
    func notShared() {
        let viewModel = makeViewModel([])

        #expect(viewModel.people.isEmpty)
        #expect(!viewModel.hasPublicLink)
        #expect(viewModel.publicLinkURL == nil)
    }
}
