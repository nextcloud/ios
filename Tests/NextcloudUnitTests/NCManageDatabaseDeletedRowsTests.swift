// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2027 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
import NextcloudKit
@testable import Nextcloud

/// The order between "a listing was asked for" and "a row was destroyed". The count is shared by
/// the whole process, so every test uses identifiers of its own.
@Suite("Database deleted rows")
struct NCManageDatabaseDeletedRowsTests {
    private func kept(_ ocIds: [String], after ticket: Int) -> [String] {
        NCManageDatabase.droppingRowsDeleted(after: ticket, from: ocIds) { $0 }
    }

    @Test("A file destroyed after the listing was asked for is left out")
    func destroyedAfterTheTicket() {
        let ocId = UUID().uuidString
        let other = UUID().uuidString
        let ticket = NCManageDatabase.listingTicket()
        NCManageDatabase.rememberDeletedRows(ocIds: [ocId])

        #expect(kept([ocId, other], after: ticket) == [other])
    }

    @Test("A file destroyed before the listing was asked for exists again")
    func destroyedBeforeTheTicket() {
        let ocId = UUID().uuidString
        NCManageDatabase.rememberDeletedRows(ocIds: [ocId])
        let ticket = NCManageDatabase.listingTicket()

        #expect(kept([ocId], after: ticket) == [ocId])
    }

    @Test("A file that was never destroyed stays")
    func neverDestroyed() {
        let ocId = UUID().uuidString
        let ticket = NCManageDatabase.listingTicket()

        #expect(kept([ocId], after: ticket) == [ocId])
    }

    @Test("A file destroyed twice counts from its last deletion")
    func destroyedAgain() {
        let ocId = UUID().uuidString
        NCManageDatabase.rememberDeletedRows(ocIds: [ocId])
        let ticket = NCManageDatabase.listingTicket()
        NCManageDatabase.rememberDeletedRows(ocIds: [ocId])

        #expect(kept([ocId], after: ticket).isEmpty)
    }

    // MARK: - On the database

    // The race itself is an order of three events: a listing is asked for, the file is deleted and
    // its row destroyed, the listing arrives. These tests put them in that order on the real database.

    private let database = NCManageDatabase.shared
    private let account = UUID().uuidString
    private let serverUrl = "https://example.invalid/remote.php/dav/files/tester/" + UUID().uuidString

    private func row(_ ocId: String, favorite: Bool = false) -> tableMetadata {
        let metadata = tableMetadata()
        metadata.account = account
        metadata.ocId = ocId
        metadata.fileId = ocId
        metadata.fileName = ocId + ".jpg"
        metadata.fileNameView = ocId + ".jpg"
        metadata.serverUrl = serverUrl
        metadata.favorite = favorite
        return metadata
    }

    private func exists(_ ocId: String) async -> Bool {
        await database.getMetadataFromOcIdAsync(ocId) != nil
    }

    @Test("A Media search asked for before the deletion does not bring the photo back")
    func mediaSearch() async {
        let ocId = UUID().uuidString
        let file = NKFile(account: account, fileName: ocId + ".jpg", ocId: ocId, serverUrl: serverUrl)
        await database.addMetadataAsync(row(ocId))

        let asked = NCManageDatabase.listingTicket()
        await database.deleteMetadataAsync(id: ocId)
        let old = await database.syncPlaceholderMetadatasAsync(files: [file], metadatas: [], ticket: asked)

        #expect(old.inserted == 0)
        #expect(await !exists(ocId))

        // Asked for after the deletion, the server names it because it exists again.
        let new = await database.syncPlaceholderMetadatasAsync(files: [file], metadatas: [], ticket: NCManageDatabase.listingTicket())

        #expect(new.inserted == 1)
        #expect(await exists(ocId))
        await database.deleteMetadataAsync(ocId: ocId)
    }

    @Test("A folder listing asked for before the deletion does not bring the file back")
    func folderListing() async {
        let deleted = UUID().uuidString
        let other = UUID().uuidString
        await database.addMetadatasAsync([row(deleted), row(other)])

        let asked = NCManageDatabase.listingTicket()
        await database.deleteMetadataAsync(id: deleted)
        await database.updateMetadatasFilesAsync([row(deleted), row(other)], serverUrl: serverUrl, account: account, ticket: asked)

        #expect(await !exists(deleted))
        #expect(await exists(other))

        await database.updateMetadatasFilesAsync([row(deleted), row(other)], serverUrl: serverUrl, account: account, ticket: NCManageDatabase.listingTicket())

        #expect(await exists(deleted))
        await database.deleteMetadatasAsync(ocIds: [deleted, other])
    }

    @Test("The favorites asked for before the deletion do not bring the file back")
    func favorites() async {
        let deleted = UUID().uuidString
        let other = UUID().uuidString
        await database.addMetadatasAsync([row(deleted, favorite: true), row(other, favorite: true)])

        let asked = NCManageDatabase.listingTicket()
        await database.deleteMetadatasAsync(ocIds: [deleted])
        await database.updateMetadatasFavoriteAsync(account: account, metadatas: [row(deleted, favorite: true), row(other, favorite: true)], ticket: asked)

        #expect(await !exists(deleted))
        #expect(await exists(other))
        await database.deleteMetadataAsync(ocId: other)
    }

    @Test("The files of a deleted folder do not come back either")
    func deletedFolder() async {
        let folder = tableMetadata()
        folder.account = account
        folder.ocId = UUID().uuidString
        folder.directory = true
        folder.fileName = "folder"
        folder.fileNameView = "folder"
        folder.serverUrl = serverUrl
        let inside = serverUrl + "/folder"
        let child = row(UUID().uuidString)
        child.serverUrl = inside
        let file = NKFile(account: account, fileName: child.fileName, ocId: child.ocId, serverUrl: inside)
        await database.createDirectory(metadata: folder)
        await database.addMetadataAsync(child)

        let asked = NCManageDatabase.listingTicket()
        await database.deleteDirectoryAndSubDirectoryAsync(serverUrl: inside, account: account)
        await database.deleteMetadataAsync(id: folder.ocId)
        let old = await database.syncPlaceholderMetadatasAsync(files: [file], metadatas: [], ticket: asked)

        #expect(old.inserted == 0)
        #expect(await !exists(child.ocId))
    }
}
