// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 zouxianxian
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import RealmSwift
import Testing
@testable import Nextcloud

@Suite("Moving folders in Files")
struct NCFileProviderMoveTests {
    private func item(_ name: String, parent: String, directory: Bool = false, account: String = "alice") -> tableMetadata {
        let item = tableMetadata()
        item.ocId = UUID().uuidString
        item.account = account
        item.fileName = name
        item.fileNameView = name
        item.serverUrl = parent
        item.serverUrlFileName = parent + "/" + name
        item.directory = directory
        return item
    }

    private func folderRecord(_ item: tableMetadata) -> tableDirectory {
        let record = tableDirectory()
        record.ocId = item.ocId
        record.account = item.account
        record.serverUrl = item.serverUrlFileName
        record.offline = true
        return record
    }

    @Test("Only an eligible non-root folder can be moved in Files")
    func folderPermissions() {
        let baseURL = "https://example.invalid"
        let home = NCUtilityFileSystem().getHomeServer(urlBase: baseURL, userId: "alice")
        let folder = item("Trip", parent: home, directory: true)
        folder.urlBase = baseURL
        folder.userId = "alice"
        folder.permissions = "RGDNVCK"
        #expect(NCMetadataPermissions.canReparentItem(folder, isRoot: false))
        #expect(!NCMetadataPermissions.canReparentItem(folder, isRoot: true))

        folder.e2eEncrypted = true
        #expect(!NCMetadataPermissions.canReparentItem(folder, isRoot: false))
        folder.e2eEncrypted = false

        folder.lock = true
        folder.lockOwner = "alice"
        #expect(NCMetadataPermissions.canReparentItem(folder, isRoot: false))
        folder.lockOwner = "bob"
        #expect(!NCMetadataPermissions.canReparentItem(folder, isRoot: false))
        folder.lockOwner = "alice"
        folder.lockOwnerType = 1
        #expect(!NCMetadataPermissions.canReparentItem(folder, isRoot: false))

        folder.lock = false
        folder.permissions = "RG"
        #expect(!NCMetadataPermissions.canReparentItem(folder, isRoot: false))
    }

    @Test("File moves reject encrypted items and encrypted destination folders")
    func encryptedMovePermissions() async throws {
        // Realm writes are skipped during first-launch maintenance.
        try #require(await NCAppStateManager.shared.waitForMaintenanceOffAsync())

        let account = UUID().uuidString
        let baseURL = "https://example.invalid"
        let home = NCUtilityFileSystem().getHomeServer(urlBase: baseURL, userId: "alice")
        let vault = item("Vault", parent: home, directory: true, account: account)
        vault.urlBase = baseURL
        vault.userId = "alice"
        vault.e2eEncrypted = true
        await NCManageDatabase.shared.addMetadataAsync(vault)

        let folder = item("Folder", parent: vault.serverUrlFileName, directory: true, account: account)
        folder.urlBase = baseURL
        folder.userId = "alice"
        folder.permissions = "V"
        #expect(!NCMetadataPermissions.canReparentItem(folder, isRoot: false))
        #expect(!NCMetadataPermissions.canMoveIntoDirectory(vault))
        #expect(!NCMetadataPermissions.canMoveIntoDirectory(folder))

        let file = item("photo.jpg", parent: vault.serverUrlFileName, account: account)
        file.urlBase = baseURL
        file.userId = "alice"
        #expect(!NCMetadataPermissions.canReparentItem(file, isRoot: false))
        file.serverUrl = home
        file.e2eEncrypted = true
        #expect(!NCMetadataPermissions.canReparentItem(file, isRoot: false))
        file.e2eEncrypted = false
        #expect(NCMetadataPermissions.canReparentItem(file, isRoot: false))
        file.lock = true
        #expect(!NCMetadataPermissions.canReparentItem(file, isRoot: false))

        folder.serverUrl = home
        #expect(NCMetadataPermissions.canMoveIntoDirectory(folder))
        #expect(!NCMetadataPermissions.canMoveIntoDirectory(file))
        await NCManageDatabase.shared.deleteMetadataAsync(id: vault.ocId)
    }

    @Test("A directory move waits for sessions and pending work in its own subtree")
    func transfersInDirectory() throws {
        let realm = try Realm(configuration: .init(inMemoryIdentifier: UUID().uuidString,
                                                  objectTypes: [tableMetadata.self, tableMetadataTag.self, NCKeyValue.self]))
        let home = "https://example.com/dav/files/alice"
        let source = item("Trip", parent: home, directory: true)
        let direct = item("photo.jpg", parent: source.serverUrlFileName)
        let nested = item("report.pdf", parent: source.serverUrlFileName + "/Day 1")
        let sibling = item("photo.jpg", parent: home + "/Trip-2")
        let otherAccount = item("photo.jpg", parent: source.serverUrlFileName, account: "bob")
        sibling.session = "upload"
        otherAccount.status = NCGlobal.shared.metadataStatusWaitUpload
        try realm.write { realm.add([source, direct, nested, sibling, otherAccount]) }

        #expect(!NCManageDatabase.hasActiveTransfers(in: realm, directory: source))
        try realm.write { direct.session = "download" }
        #expect(NCManageDatabase.hasActiveTransfers(in: realm, directory: source))
        try realm.write {
            direct.session = ""
            nested.status = NCGlobal.shared.metadataStatusWaitUpload
        }
        #expect(NCManageDatabase.hasActiveTransfers(in: realm, directory: source))
        try realm.write {
            nested.status = NCGlobal.shared.metadataStatusNormal
            source.status = NCGlobal.shared.metadataStatusWaitMove
        }
        #expect(NCManageDatabase.hasActiveTransfers(in: realm, directory: source))
        try realm.write { source.status = NCGlobal.shared.metadataStatusNormal }
        #expect(!NCManageDatabase.hasActiveTransfers(in: realm, directory: source))
    }

    @Test("Reparenting updates the moved subtree and preserves other cached items", arguments: ["Trip", "New trip"])
    func moveSubtree(destinationName: String) throws {
        let realm = try Realm(configuration: .init(inMemoryIdentifier: UUID().uuidString,
                                                  objectTypes: [tableDirectory.self, tableMetadata.self, tableMetadataTag.self, NCKeyValue.self]))
        let home = "https://example.com/dav/files/alice"
        let source = item("Trip", parent: home, directory: true)
        source.path = "/dav/files/alice/"
        let nested = item("Day 1", parent: source.serverUrlFileName, directory: true)
        let photo = item("photo.jpg", parent: nested.serverUrlFileName)
        photo.path = "/dav/files/alice/Trip/Day 1/"
        photo.fileNameView = "pending name.jpg"
        let sibling = item("Trip 2", parent: home, directory: true)
        let neighbor = item("other.jpg", parent: sibling.serverUrlFileName)
        let otherAccount = item("other.jpg", parent: nested.serverUrlFileName, account: "bob")
        let sourceFolder = folderRecord(source)
        let nestedFolder = folderRecord(nested)
        let siblingFolder = folderRecord(sibling)
        let destination = home + "/Archive"
        let newPath = destination + "/" + destinationName
        try realm.write {
            realm.add([source, nested, photo, sibling, neighbor, otherAccount])
            realm.add([sourceFolder, nestedFolder, siblingFolder])
        }
        try realm.write {
            NCManageDatabase.moveDirectory(in: realm, metadata: source, toParentURL: destination, newName: destinationName)
        }

        #expect(source.serverUrl == destination)
        #expect(source.fileName == destinationName)
        #expect(source.fileNameView == destinationName)
        #expect(source.serverUrlFileName == newPath)
        #expect(source.path == "/dav/files/alice/Archive/")
        #expect(sourceFolder.serverUrl == newPath)
        #expect(nested.serverUrl == newPath)
        #expect(nested.serverUrlFileName == newPath + "/Day 1")
        #expect(nestedFolder.serverUrl == newPath + "/Day 1")
        #expect(nestedFolder.offline)
        #expect(photo.serverUrl == newPath + "/Day 1")
        #expect(photo.serverUrlFileName == newPath + "/Day 1/photo.jpg")
        #expect(photo.fileNameView == "pending name.jpg")
        #expect(photo.path == "/dav/files/alice/Archive/" + destinationName + "/Day 1/")
        #expect(siblingFolder.serverUrl == home + "/Trip 2")
        #expect(neighbor.serverUrl == home + "/Trip 2")
        #expect(otherAccount.serverUrl == home + "/Trip/Day 1")
    }

    @MainActor
    @Test("A file MOVE commits the new name and parent together and preserves cached bytes",
          arguments: [(true, false, "after.txt"), (false, false, "after.txt"), (true, true, "after.txt"), (true, false, "BEFORE.TXT")])
    func moveAndRenameFile(cached: Bool, occupied: Bool, newName: String) throws {
        let realm = try Realm(configuration: .init(inMemoryIdentifier: UUID().uuidString,
                                                  objectTypes: [tableMetadata.self, tableLocalFile.self, tableMetadataTag.self, NCKeyValue.self]))
        let home = "https://example.com/dav/files/alice"
        let source = item("before.txt", parent: home)
        source.urlBase = "https://example.com"
        source.userId = "alice"
        source.path = "/dav/files/alice/"
        let local = tableLocalFile()
        local.ocId = source.ocId
        local.account = source.account
        local.fileName = source.fileName
        local.offline = true
        try realm.write {
            realm.add(source)
            if cached { realm.add(local) }
        }

        let directory = URL(fileURLWithPath: NCUtilityFileSystem().getDirectoryProviderStorageOcId(source.ocId, userId: source.userId, urlBase: source.urlBase))
        defer { try? FileManager.default.removeItem(at: directory) }
        let oldURL = directory.appendingPathComponent("before.txt")
        let newURL = directory.appendingPathComponent(newName)
        let bytes = Data("original".utf8)
        let existing = Data("occupied".utf8)
        if cached { try bytes.write(to: oldURL) }
        if occupied { try existing.write(to: newURL) }

        // Each commit on this Realm synchronously notifies its observer on the main thread.
        var committedLocations: [String] = []
        let token = realm.observe { _, _ in committedLocations.append(source.serverUrlFileName) }
        defer { token.invalidate() }
        let originalSource = source.detachedCopy()
        let move = {
            try NCManageDatabase.moveFile(in: realm, metadata: originalSource, toParentURL: home + "/Archive", newName: newName)
        }

        if occupied {
            do {
                try move()
                Issue.record("Moving onto an existing cached original should fail")
            } catch {
                #expect((error as NSError).domain == NSCocoaErrorDomain)
                #expect((error as NSError).code == NSFileWriteFileExistsError)
            }
            #expect(committedLocations.isEmpty)
            #expect(source.serverUrl == home)
            #expect(source.fileName == "before.txt")
            #expect(local.fileName == "before.txt")
            #expect(try Data(contentsOf: oldURL) == bytes)
            #expect(try Data(contentsOf: newURL) == existing)
        } else {
            try move()
            try move()
            #expect(committedLocations == [home + "/Archive/" + newName])
            #expect(source.fileName == newName)
            #expect(source.fileNameView == newName)
            #expect(source.serverUrl == home + "/Archive")
            #expect(source.path == "/dav/files/alice/Archive/")
            let cachedNames = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(!cachedNames.contains("before.txt"))
            if cached {
                #expect(cachedNames.contains(newName))
                #expect(local.fileName == newName)
                #expect(local.offline)
                #expect(try Data(contentsOf: newURL) == bytes)
                if newName == "after.txt" {
                    // A second cache entry is still a conflict when replaying a completed MOVE.
                    try existing.write(to: oldURL)
                    #expect(throws: CocoaError(.fileWriteFileExists)) { try move() }
                    #expect(try Data(contentsOf: oldURL) == existing)
                    #expect(try Data(contentsOf: newURL) == bytes)
                    #expect(committedLocations.count == 1)
                }
            } else {
                #expect(realm.objects(tableLocalFile.self).isEmpty)
                #expect(!FileManager.default.fileExists(atPath: newURL.path))
            }
        }
    }
}
