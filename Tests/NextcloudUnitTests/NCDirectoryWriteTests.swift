// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Sven Bär
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import RealmSwift
import Testing
@testable import Nextcloud

@Suite("Directory records")
struct NCDirectoryWriteTests {
    private let account = "account"
    private let homeServerUrl = "https://example.com/remote.php/dav/files/user"

    private func makeRealm() throws -> Realm {
        try Realm(configuration: Realm.Configuration(
            inMemoryIdentifier: UUID().uuidString,
            objectTypes: [tableDirectory.self, tableMetadata.self, tableMetadataTag.self, NCKeyValue.self]
        ))
    }

    private func makeFolder(ocId: String, fileName: String = "Projects", account: String? = nil, etag: String = "etag") -> tableMetadata {
        let metadata = tableMetadata()
        metadata.account = account ?? self.account
        metadata.ocId = ocId
        metadata.fileId = ocId
        metadata.fileName = fileName
        metadata.fileNameView = fileName
        metadata.serverUrl = homeServerUrl
        metadata.directory = true
        metadata.etag = etag
        return metadata
    }

    private func write(_ metadata: tableMetadata, in realm: Realm) throws {
        try realm.write {
            NCManageDatabase.writeDirectory(metadata: metadata, withEtag: true, in: realm)
        }
    }

    private func directories(at fileName: String, account: String? = nil, in realm: Realm) -> Results<tableDirectory> {
        realm.objects(tableDirectory.self)
            .filter("account == %@ AND serverUrl == %@", account ?? self.account, homeServerUrl + "/" + fileName)
    }

    @Test("A folder replaced at the same path keeps only the record of the new folder")
    func replacedFolderRemovesStaleRecord() throws {
        let realm = try makeRealm()
        try write(makeFolder(ocId: "00000001instance"), in: realm)
        try write(makeFolder(ocId: "00000002instance"), in: realm)

        let records = directories(at: "Projects", in: realm)
        #expect(records.count == 1)
        #expect(records.first?.ocId == "00000002instance")
        #expect(realm.objects(tableMetadata.self).filter("ocId == %@", "00000001instance").isEmpty)
        #expect(realm.objects(tableMetadata.self).filter("ocId == %@", "00000002instance").count == 1)
    }

    @Test("Writing the same folder again updates its record")
    func sameFolderUpdatesRecord() throws {
        let realm = try makeRealm()
        try write(makeFolder(ocId: "00000001instance", etag: "old"), in: realm)
        try write(makeFolder(ocId: "00000001instance", etag: "new"), in: realm)

        let records = directories(at: "Projects", in: realm)
        #expect(records.count == 1)
        #expect(records.first?.etag == "new")
    }

    @Test("A folder renamed on the server moves its record to the new path")
    func renamedFolderUpdatesPath() throws {
        let realm = try makeRealm()
        try write(makeFolder(ocId: "00000001instance"), in: realm)
        try write(makeFolder(ocId: "00000001instance", fileName: "Renamed"), in: realm)

        let records = realm.objects(tableDirectory.self)
        #expect(records.count == 1)
        #expect(records.first?.serverUrl.hasSuffix("/Renamed") == true)
        #expect(directories(at: "Projects", in: realm).isEmpty)
    }

    @Test("Folders at other paths or of other accounts are kept")
    func otherRecordsAreKept() throws {
        let realm = try makeRealm()
        try write(makeFolder(ocId: "00000001instance", fileName: "Other"), in: realm)
        try write(makeFolder(ocId: "00000002instance", account: "other"), in: realm)
        try write(makeFolder(ocId: "00000003instance"), in: realm)

        #expect(directories(at: "Other", in: realm).first?.ocId == "00000001instance")
        #expect(directories(at: "Projects", account: "other", in: realm).first?.ocId == "00000002instance")
        #expect(directories(at: "Projects", in: realm).first?.ocId == "00000003instance")
        #expect(realm.objects(tableDirectory.self).count == 3)
    }

    // MARK: - Folder listings

    private func writeListing(_ children: [tableMetadata], listedOcIds: Set<String>?, in realm: Realm) throws {
        try realm.write {
            NCManageDatabase.writeFolderListing(folder: nil, children: children, account: account, serverUrl: homeServerUrl, listedOcIds: listedOcIds, in: realm)
        }
    }

    private func hasMetadata(_ ocId: String, in realm: Realm) -> Bool {
        realm.object(ofType: tableMetadata.self, forPrimaryKey: ocId) != nil
    }

    @Test("Listing a folder again updates its subfolders")
    func listingAgainUpdatesSubfolders() throws {
        let realm = try makeRealm()
        try writeListing([makeFolder(ocId: "1", etag: "old")], listedOcIds: ["1"], in: realm)
        try writeListing([makeFolder(ocId: "1", etag: "new")], listedOcIds: ["1"], in: realm)

        #expect(hasMetadata("1", in: realm))
        #expect(directories(at: "Projects", in: realm).count == 1)
        #expect(directories(at: "Projects", in: realm).first?.etag == "new")
    }

    @Test("Items that are no longer listed are removed only after the last page")
    func unlistedItemsAreRemovedAfterLastPage() throws {
        let realm = try makeRealm()
        let folders = ["1", "2", "3"].map { makeFolder(ocId: $0, fileName: "Folder \($0)") }
        try writeListing(folders, listedOcIds: ["1", "2", "3"], in: realm)

        try writeListing([makeFolder(ocId: "1", fileName: "Folder 1")], listedOcIds: nil, in: realm)
        #expect(hasMetadata("2", in: realm))
        #expect(hasMetadata("3", in: realm))

        try writeListing([makeFolder(ocId: "2", fileName: "Folder 2")], listedOcIds: ["1", "2"], in: realm)
        #expect(hasMetadata("1", in: realm))
        #expect(hasMetadata("2", in: realm))
        #expect(!hasMetadata("3", in: realm))
    }

    @Test("Removing unlisted items keeps running transfers and other folders")
    func unrelatedItemsAreKept() throws {
        let realm = try makeRealm()
        let uploading = makeFolder(ocId: "uploading", fileName: "upload.txt")
        uploading.directory = false
        uploading.status = NCGlobal.shared.metadataStatusUploading
        let elsewhere = makeFolder(ocId: "elsewhere", fileName: "Elsewhere")
        elsewhere.serverUrl = homeServerUrl + "/Other"
        try write(makeFolder(ocId: "other", account: "other"), in: realm)
        try realm.write { realm.add([uploading, elsewhere]) }

        try writeListing([], listedOcIds: [], in: realm)

        #expect(hasMetadata("uploading", in: realm))
        #expect(hasMetadata("elsewhere", in: realm))
        #expect(hasMetadata("other", in: realm))
    }
}
