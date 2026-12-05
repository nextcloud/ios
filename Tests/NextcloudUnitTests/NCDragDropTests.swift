// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 zouxianxian
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@MainActor
@Suite("External file drops")
struct NCDragDropTests {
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
        let firstDrop = Task {
            await NCDragDrop().uploadFile(named: "photo.jpg", contents: .success(original), serverUrl: serverUrl, session: session, controller: nil)
        }
        if !overlapping {
            await firstDrop.value
        }
        await NCDragDrop().uploadFile(named: "photo.jpg", contents: .success(second), serverUrl: serverUrl, session: session, controller: nil)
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
