// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

/// The index keeps its files in the app's shared folder, so the tests run one at a time and use
/// an account and a language of their own.
@Suite("Media label index", .serialized)
struct NCMediaLabelIndexTests {
    private let account = "labels-test-\(UUID().uuidString) https://example.invalid"
    private let language = "zz-test-\(UUID().uuidString)"

    /// Writes the labels of an account as the index saves them.
    private func writeLabels(_ labels: [String: [String: Any]], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: labels).write(to: url)
    }

    private func photo(_ ocId: String, etag: String) -> NCMediaLabelIndex.Photo {
        NCMediaLabelIndex.Photo(ocId: ocId, etag: etag, previewPath: "/nonexistent/\(ocId).jpg")
    }

    @Test
    func savedGivesThePhotosOfEachLabel() async throws {
        let index = NCMediaLabelIndex()
        let url = await index.fileURL(account: account)
        try writeLabels([
            "a": ["etag": "1", "labels": ["kitchen", "dog"]],
            "b": ["etag": "1", "labels": ["kitchen"]]
        ], to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await index.saved(photos: [photo("a", etag: "1"), photo("b", etag: "1")], account: account)

        #expect(result["kitchen"].map(Set.init) == ["a", "b"])
        #expect(result["dog"] == ["a"])
    }

    @Test
    func savedLeavesOutChangedAndUnknownPhotos() async throws {
        let index = NCMediaLabelIndex()
        let url = await index.fileURL(account: account)
        try writeLabels([
            "changed": ["etag": "1", "labels": ["kitchen"]],
            "gone": ["etag": "1", "labels": ["kitchen"]]
        ], to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await index.saved(photos: [photo("changed", etag: "2"), photo("new", etag: "1")], account: account)

        #expect(result.isEmpty)
    }

    @Test
    func savedHidesGenericAndRedundantLabels() async throws {
        let index = NCMediaLabelIndex()
        let url = await index.fileURL(account: account)
        try writeLabels(["a": ["etag": "1", "labels": ["dog", "canine", "mammal", "structure"]]], to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = await index.saved(photos: [photo("a", etag: "1")], account: account)

        #expect(Set(result.keys) == ["dog"])
    }

    @Test
    func updateKeepsTheSavedLabelsWhenNoPreviewIsLeftToAnalyze() async throws {
        let index = NCMediaLabelIndex()
        let url = await index.fileURL(account: account)
        try writeLabels(["a": ["etag": "1", "labels": ["kitchen"]]], to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        // "new" has no saved preview, so there is nothing to analyze.
        let result = await index.update(photos: [photo("a", etag: "1"), photo("new", etag: "1")], account: account) { _, _ in }

        #expect(result == ["kitchen": ["a"]])
    }

    @Test
    func updateForgetsThePhotosThatAreGone() async throws {
        let index = NCMediaLabelIndex()
        let url = await index.fileURL(account: account)
        try writeLabels([
            "a": ["etag": "1", "labels": ["kitchen"]],
            "gone": ["etag": "1", "labels": ["dog"]]
        ], to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        _ = await index.update(photos: [photo("a", etag: "1")], account: account) { _, _ in }

        let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(saved.map { Set($0.keys) } == ["a"])
    }

    @Test
    func namesAreSavedForTheNextLaunch() async {
        let index = NCMediaLabelIndex()
        await index.addNames(["kitchen": "cucina"], language: language)
        await index.addNames(["dog": "cane"], language: language)
        let url = await index.namesURL(language: language)
        defer { try? FileManager.default.removeItem(at: url) }

        // A new index stands for the app launched again.
        let names = await NCMediaLabelIndex().names(language: language)

        #expect(names == ["kitchen": "cucina", "dog": "cane"])
    }

    @Test
    func removeAccountDeletesItsLabelsAndTheNames() async throws {
        let index = NCMediaLabelIndex()
        let url = await index.fileURL(account: account)
        try writeLabels(["a": ["etag": "1", "labels": ["kitchen"]]], to: url)
        await index.addNames(["kitchen": "cucina"], language: language)
        let namesURL = await index.namesURL(language: language)
        _ = await index.saved(photos: [photo("a", etag: "1")], account: account)

        await index.removeAccount(account)

        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: namesURL.path))
        #expect(await index.saved(photos: [photo("a", etag: "1")], account: account).isEmpty)
        #expect(await index.names(language: language).isEmpty)
    }
}
