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
}
