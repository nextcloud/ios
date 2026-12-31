// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

/// Only what the index decides by itself is tested: which photos it compares and how it groups
/// them. The feature prints come from Vision, which needs real pictures.
@Suite("Media duplicate index")
struct NCMediaDuplicateIndexTests {
    private func photo(_ ocId: String, seconds: TimeInterval, size: Int64 = 0) -> NCMediaDuplicateIndex.Photo {
        NCMediaDuplicateIndex.Photo(ocId: ocId, etag: "1", date: Date(timeIntervalSince1970: seconds), size: size, previewPath: "/nonexistent/\(ocId).jpg")
    }

    @Test("Photos taken in the same second are compared")
    func candidatesShareTheSecond() {
        let candidates = NCMediaDuplicateIndex.candidates([
            photo("a", seconds: 100.2),
            photo("b", seconds: 100.9),
            photo("d", seconds: 101),
            photo("e", seconds: 500),
            photo("f", seconds: 500)
        ])
        // The newest moment first.
        #expect(candidates.map { $0.map(\.ocId) } == [["e", "f"], ["a", "b"]])
    }

    @Test("Photos whose files have the same size are compared, whatever their date")
    func candidatesShareTheSize() {
        let candidates = NCMediaDuplicateIndex.candidates([
            photo("a", seconds: 100, size: 221),
            photo("b", seconds: 9000, size: 221),
            photo("c", seconds: 9000, size: 300),
            photo("d", seconds: 200, size: 0),
            photo("e", seconds: 300, size: 0),
            photo("f", seconds: 400, size: 77)
        ])
        // "c" shares its second with "b", which shares its size with "a"; an unknown size joins nothing.
        #expect(candidates.map { $0.map(\.ocId) } == [["a", "b", "c"]])
    }

    @Test("Photos that look the same are grouped, the others are left out")
    func groupsByDistance() {
        let prints: [String: [Float]] = ["a": [0, 0], "b": [0.1, 0], "c": [1, 1], "d": [1, 1.1], "e": [5, 5]]
        let groups = NCMediaDuplicateIndex.groups(["a", "b", "c", "d", "e", "noPrint"], prints: prints, maximumDistance: 0.25)
        #expect(groups == [["a", "b"], ["c", "d"]])
    }

    @Test("Three copies end up together even when the first and the last are further apart")
    func groupsGrowFromEveryCopy() {
        let prints: [String: [Float]] = ["a": [0], "b": [0.4], "c": [0.2]]
        #expect(NCMediaDuplicateIndex.groups(["a", "b", "c"], prints: prints, maximumDistance: 0.25) == [["a", "c", "b"]])
    }

    @Test("Prints of different lengths are never the same picture")
    func distanceNeedsTheSameLength() {
        #expect(NCMediaDuplicateIndex.distance([3, 0], [0, 4]) == 5)
        #expect(NCMediaDuplicateIndex.distance([1], [1, 1]) > NCMediaDuplicateIndex.maximumDistance)
        #expect(NCMediaDuplicateIndex.distance([], []) > NCMediaDuplicateIndex.maximumDistance)
    }

    @Test("Merge keeps a Live Photo before a still one, then the largest copy")
    func mergeKeepsTheBestCopy() {
        func copy(_ ocId: String, size: Int64, live: Bool = false) -> AlbumPhoto {
            let metadata = tableMetadata()
            metadata.ocId = ocId
            metadata.size = size
            metadata.livePhotoFile = live ? "movie" : ""
            return AlbumPhoto(metadata: metadata)
        }
        // The still copy is larger, as a JPEG made from the Live Photo's HEIC is.
        #expect(MediaDuplicatesScreen.copyToKeep([copy("a", size: 900), copy("b", size: 300, live: true)])?.metadata.ocId == "b")
        #expect(MediaDuplicatesScreen.copyToKeep([copy("a", size: 100, live: true), copy("b", size: 300, live: true)])?.metadata.ocId == "b")
        let kept = MediaDuplicatesScreen.copyToKeep([copy("a", size: 100), copy("b", size: 300), copy("c", size: 200)])
        #expect(kept?.metadata.ocId == "b")
        // The same file twice: one of them, the same one whatever the order.
        #expect(MediaDuplicatesScreen.copyToKeep([copy("b", size: 1), copy("a", size: 1)])?.metadata.ocId == "a")
        #expect(MediaDuplicatesScreen.copyToKeep([copy("a", size: 1), copy("b", size: 1)])?.metadata.ocId == "a")
    }

    @Test("Copies are identical when they are the same size, which two shots of a burst are not")
    func identicalCopies() {
        func copy(_ ocId: String, size: Int64) -> AlbumPhoto {
            let metadata = tableMetadata()
            metadata.ocId = ocId
            metadata.size = size
            return AlbumPhoto(metadata: metadata)
        }
        #expect(MediaDuplicatesScreen.isIdentical([copy("a", size: 500), copy("b", size: 500), copy("c", size: 500)]))
        #expect(!MediaDuplicatesScreen.isIdentical([copy("a", size: 500), copy("b", size: 500), copy("c", size: 501)]))
        // A size that is not known says nothing.
        #expect(!MediaDuplicatesScreen.isIdentical([copy("a", size: 0), copy("b", size: 0)]))
    }

    @Test("The last result is given back without comparing again, and forgotten with the account")
    func savedGroups() async throws {
        let account = "duplicates-test-\(UUID().uuidString) https://example.invalid"
        let index = NCMediaDuplicateIndex()
        let url = await index.groupsURL(account: account)
        #expect(await index.saved(account: account).isEmpty)

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListEncoder().encode([["a", "b"], ["c", "d", "e"]]).write(to: url)
        #expect(await index.saved(account: account) == [["a", "b"], ["c", "d", "e"]])

        await index.removeAccount(account)
        #expect(await index.saved(account: account).isEmpty)
    }
}
