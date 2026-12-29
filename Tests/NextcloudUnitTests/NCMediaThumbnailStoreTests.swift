// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Media thumbnail store")
struct NCMediaThumbnailStoreTests {
    /// A new empty directory for each test, removed by the test that made it.
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("NCMediaThumbnailStoreTests-" + UUID().uuidString)

    private func cleanUp() {
        try? FileManager.default.removeItem(at: directory)
    }

    @Test("A stored thumbnail is read back, and only for its version")
    func storeAndRead() {
        defer { cleanUp() }
        let store = NCMediaThumbnailStore(directory: directory)
        let first = Data([1, 2, 3])
        let second = Data([4, 5, 6, 7])

        store.store(first, id: "a", version: "etag1")
        store.store(second, id: "b", version: "etag1")

        #expect(store.thumbnail(id: "a", version: "etag1") == first)
        #expect(store.thumbnail(id: "b", version: "etag1") == second)
        #expect(store.thumbnail(id: "a", version: "etag2") == nil)
        #expect(store.thumbnail(id: "c", version: "etag1") == nil)
        #expect(store.contains(id: "a", version: "etag1"))
        #expect(!store.contains(id: "a", version: "etag2"))
        #expect(store.count == 2)
    }

    @Test("A new version of a photo replaces the old thumbnail")
    func newVersionReplaces() {
        defer { cleanUp() }
        let store = NCMediaThumbnailStore(directory: directory)

        store.store(Data([1]), id: "a", version: "etag1")
        store.store(Data([2, 2]), id: "a", version: "etag2")

        #expect(store.thumbnail(id: "a", version: "etag1") == nil)
        #expect(store.thumbnail(id: "a", version: "etag2") == Data([2, 2]))
        #expect(store.count == 1)
    }

    @Test("Thumbnails are still there when the store is opened again")
    func persistence() {
        defer { cleanUp() }
        var store: NCMediaThumbnailStore? = NCMediaThumbnailStore(directory: directory)

        store?.store(Data([1]), id: "a", version: "etag1")
        store?.store(Data([2, 2]), id: "a", version: "etag2")
        store?.store(Data([3, 3, 3]), id: "ü", version: "etag1")
        store = nil

        let reopened = NCMediaThumbnailStore(directory: directory)
        #expect(reopened.count == 2)
        #expect(reopened.thumbnail(id: "a", version: "etag2") == Data([2, 2]))
        #expect(reopened.thumbnail(id: "ü", version: "etag1") == Data([3, 3, 3]))

        // It keeps appending after what was there.
        reopened.store(Data([4]), id: "c", version: "etag1")
        #expect(reopened.thumbnail(id: "c", version: "etag1") == Data([4]))
        #expect(reopened.thumbnail(id: "ü", version: "etag1") == Data([3, 3, 3]))
    }

    @Test("A data file cut short loses only the thumbnails that were cut")
    func truncatedData() throws {
        defer { cleanUp() }
        var store: NCMediaThumbnailStore? = NCMediaThumbnailStore(directory: directory)

        store?.store(Data([1, 1]), id: "a", version: "etag1")
        store?.store(Data([2, 2, 2]), id: "b", version: "etag1")
        store = nil

        let handle = try FileHandle(forWritingTo: directory.appendingPathComponent("thumbnails.data"))
        try handle.truncate(atOffset: 3)
        try handle.close()

        let reopened = NCMediaThumbnailStore(directory: directory)
        #expect(reopened.thumbnail(id: "a", version: "etag1") == Data([1, 1]))
        #expect(reopened.thumbnail(id: "b", version: "etag1") == nil)
        #expect(!reopened.contains(id: "b", version: "etag1"))
    }

    @Test("An index cut short in the middle of a record keeps the records before it")
    func truncatedIndex() throws {
        defer { cleanUp() }
        var store: NCMediaThumbnailStore? = NCMediaThumbnailStore(directory: directory)

        store?.store(Data([1, 1]), id: "a", version: "etag1")
        store?.store(Data([2, 2, 2]), id: "b", version: "etag1")
        store = nil

        let indexURL = directory.appendingPathComponent("thumbnails.index")
        let index = try Data(contentsOf: indexURL)
        try index.dropLast(3).write(to: indexURL)

        let reopened = NCMediaThumbnailStore(directory: directory)
        #expect(reopened.thumbnail(id: "a", version: "etag1") == Data([1, 1]))
        #expect(reopened.thumbnail(id: "b", version: "etag1") == nil)
    }

    @Test("An index of another format starts an empty store")
    func unknownFormat() throws {
        defer { cleanUp() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("something else".utf8).write(to: directory.appendingPathComponent("thumbnails.index"))

        let store = NCMediaThumbnailStore(directory: directory)
        #expect(store.count == 0)

        store.store(Data([1]), id: "a", version: "etag1")
        #expect(store.thumbnail(id: "a", version: "etag1") == Data([1]))
    }

    @Test("Removing all empties the store and it can be filled again")
    func removeAll() {
        defer { cleanUp() }
        let store = NCMediaThumbnailStore(directory: directory)

        store.store(Data([1]), id: "a", version: "etag1")
        store.removeAll()

        #expect(store.count == 0)
        #expect(store.thumbnail(id: "a", version: "etag1") == nil)

        store.store(Data([2]), id: "a", version: "etag1")
        #expect(store.thumbnail(id: "a", version: "etag1") == Data([2]))
    }
}
