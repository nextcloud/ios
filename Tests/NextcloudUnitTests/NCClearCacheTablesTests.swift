// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import RealmSwift
import Testing
@testable import Nextcloud

@Suite("Clear cache tables")
struct NCClearCacheTablesTests {
    private let cacheTableNames = NCManageDatabase.cacheTables.map { $0.className() }
    private let keptTableNames = NCManageDatabase.keptTables.map { $0.className() }

    @Test("Every Realm table is either cleared or kept by Clear cache")
    func everyTableIsClassified() throws {
        // Without explicit object types Realm uses every model class in the app.
        let realm = try Realm(configuration: Realm.Configuration(inMemoryIdentifier: UUID().uuidString))
        let schemaTableNames = Set(realm.schema.objectSchema.map(\.className))
        let classifiedTableNames = Set(cacheTableNames + keptTableNames)

        #expect(schemaTableNames.subtracting(classifiedTableNames).isEmpty,
                "Add these tables to NCManageDatabase.cacheTables or keptTables")
        #expect(classifiedTableNames.subtracting(schemaTableNames).isEmpty)
    }

    @Test("No table is both cleared and kept, or listed twice")
    func listsDoNotOverlap() {
        #expect(Set(cacheTableNames).isDisjoint(with: keptTableNames))
        #expect(Set(cacheTableNames).count == cacheTableNames.count)
        #expect(Set(keptTableNames).count == keptTableNames.count)
    }

    @Test("Files made available offline stay so after Clear cache")
    func offlineFilesStay() throws {
        let realm = try Realm(configuration: Realm.Configuration(inMemoryIdentifier: UUID().uuidString, objectTypes: [tableLocalFile.self]))
        try realm.write {
            let downloaded = tableLocalFile()
            downloaded.ocId = "downloaded"
            let offline = tableLocalFile()
            offline.ocId = "offline"
            offline.offline = true
            realm.add([downloaded, offline])
            NCManageDatabase.clearLocalFilesCache(in: realm)
        }

        #expect(realm.objects(tableLocalFile.self).map(\.ocId) == ["offline"])
    }
}
