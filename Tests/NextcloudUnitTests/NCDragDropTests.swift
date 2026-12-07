// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 zouxianxian
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import RealmSwift
import Testing
@testable import Nextcloud

@MainActor
@Suite("External file drops")
struct NCDragDropTests {
    init() async throws {
        // The host suspends queue writes while it opens the shared Realm on first launch.
        let deadline = ContinuousClock.now + .seconds(10)
        while isSuspendingDatabaseOperation || Realm.Configuration.defaultConfiguration.fileURL?.lastPathComponent != databaseName {
            try #require(ContinuousClock.now < deadline, "The upload database did not become ready.")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test("Same-name drops retain both payloads under their queued names", arguments: [false, true])
    func duplicatePhotos(overlapping: Bool) async throws {
        let user = UUID().uuidString
        let session = NCSession.Session(account: user, urlBase: "https://example.invalid", user: user, userId: user)
        let fileSystem = NCUtilityFileSystem()
        let serverUrl = fileSystem.getHomeServer(session: session)
        let storage = fileSystem.getDocumentStorage(userId: user, urlBase: session.urlBase)
        try #require(!storage.isEmpty)
        defer { try? FileManager.default.removeItem(atPath: storage) }

        let original = Data("blue photo".utf8)
        let second = Data("red photo".utf8)

        func drop(_ bytes: Data) async {
            let dragDrop = NCDragDrop { name, serverUrl, account in
                fileSystem.createFileName(name, serverUrl: serverUrl, account: account)
            }
            await dragDrop.uploadFile(named: "photo.jpg", contents: .success(bytes), serverUrl: serverUrl, session: session, controller: nil)
        }

        let firstDrop = Task { await drop(original) }
        if !overlapping {
            await firstDrop.value
        }
        await drop(second)
        await firstDrop.value

        let database = NCManageDatabase.shared
        let predicate = NSPredicate(format: "account == %@ AND serverUrl == %@", user, serverUrl)
        let queued = database.getMetadatas(predicate: predicate)
        await database.deleteMetadataAsync(predicate: predicate)
        #expect(Set(queued.map(\.fileName)) == ["photo.jpg", "photo 1.jpg"])
        let payloads = try queued.map { metadata in
            let path = URL(fileURLWithPath: storage).appendingPathComponent(metadata.ocId).appendingPathComponent(metadata.fileName)
            let bytes = try Data(contentsOf: path)
            #expect(Int64(bytes.count) == metadata.size)
            if !overlapping {
                #expect(bytes == (metadata.fileName == "photo.jpg" ? original : second))
            }
            return bytes
        }
        #expect(payloads.count == 2)
        #expect(Set(payloads) == [original, second])
    }
}
