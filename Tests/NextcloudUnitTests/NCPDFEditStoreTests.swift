// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Benjamin Eberhardt
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Quick Look PDF saves")
struct NCPDFEditStoreTests {
    private let provider = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var domain: URL { provider.appendingPathComponent("account") }
    private var store: NCPDFEditStore { NCPDFEditStore(domain: domain, account: "user") }
    private var cache: URL { domain.appendingPathComponent("42/Exam.pdf") }

    private func clean() {
        try? FileManager.default.removeItem(at: provider)
    }

    private func capture(_ text: String, etag: String = "v1", ocId: String = "42") throws -> NCPDFEditStore.Edit {
        try FileManager.default.createDirectory(at: domain, withIntermediateDirectories: true)
        let callback = provider.appendingPathComponent("QuickLook.pdf")
        try Data(text.utf8).write(to: callback)
        defer { try? FileManager.default.removeItem(at: callback) }
        return try store.capture(from: callback, ocId: ocId, fileName: "Exam.pdf", serverUrl: "https://example.invalid/files/", etag: etag)
    }

    @Test func offlineSaveSurvivesRelaunchAndCacheEviction() throws {
        defer { clean() }
        let draft = try capture("red ink")
        let edit = try store.publish(draft, copyName: nil, replacing: nil, uploading: nil)
        try store.install(edit)
        #expect(try Data(contentsOf: cache) == Data("red ink".utf8))
        #expect(NCPDFEditStore.hasPendingEdits(in: provider))
        #expect(NCPDFEditStore.protects("42", in: domain))
        #expect(!NCPDFEditStore.protects("43", in: domain))
        try Data("stale server".utf8).write(to: cache)
        let restored = try #require(try store.current("42"))
        #expect(try Data(contentsOf: store.payload(restored)) == Data("red ink".utf8))
        try FileManager.default.removeItem(at: cache)
        try store.install(restored)
        try store.finish(restored, etag: "v2")
        #expect(store.all().isEmpty)
        #expect(!NCPDFEditStore.hasPendingEdits(in: provider))
        #expect(try Data(contentsOf: cache) == Data("red ink".utf8))
    }

    @Test func cacheClearPreservesEditsMadeAfterTheInitialCheck() throws {
        defer { clean() }
        let disposable = domain.appendingPathComponent("other/download.pdf")
        try FileManager.default.createDirectory(at: disposable.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("cached download".utf8).write(to: disposable)
        #expect(!NCPDFEditStore.hasPendingEdits(in: provider))

        // While Settings awaits cancellation, a second scene saves and starts another draft.
        let edit = try store.publish(capture("ink"), copyName: nil, replacing: nil, uploading: nil)
        try store.install(edit)
        let draft = try capture("more ink")
        let copy = try store.publish(capture("copy"), copyName: "Exam 1.pdf", replacing: nil, uploading: nil)
        try NCPDFEditStore.clearProviderCache(in: provider)

        let reopened = NCPDFEditStore(domain: domain, account: "user")
        #expect(!FileManager.default.fileExists(atPath: disposable.path))
        #expect(try reopened.current("42") == edit)
        #expect(Set(reopened.all().map(\.id)) == Set([edit.id, draft.id, copy.id]))
        #expect(try Data(contentsOf: reopened.payload(edit)) == Data("ink".utf8))
        #expect(try Data(contentsOf: reopened.payload(draft)) == Data("more ink".utf8))
        #expect(try Data(contentsOf: reopened.payload(copy)) == Data("copy".utf8))
        #expect(try Data(contentsOf: cache) == Data("ink".utf8))
    }

    @Test func crashAfterPublicationKeepsNewestRevisionBeforeInstallation() throws {
        defer { clean() }
        let first = try store.publish(capture("A"), copyName: nil, replacing: nil, uploading: nil)
        try store.install(first)
        let second = try store.publish(capture("AB"), copyName: nil, replacing: first.id, uploading: nil)
        // Simulate process death before install. Reconstruct the store using only its on-disk state.
        let relaunched = NCPDFEditStore(domain: domain, account: "user")
        let current = try #require(try relaunched.current("42"))
        #expect(current == second)
        #expect(try Data(contentsOf: relaunched.payload(current)) == Data("AB".utf8))
        try relaunched.install(current)
        #expect(try Data(contentsOf: cache) == Data("AB".utf8))
        #expect(!FileManager.default.fileExists(atPath: relaunched.payload(first).path))
    }

    @Test func draftAndCopyDoNotOverwriteOriginal() throws {
        defer { clean() }
        let draft = try capture("marks")
        #expect(!draft.isReady(at: .distantFuture))
        #expect(draft.headers == nil)
        #expect(try store.current("42") == nil)
        let copy = try store.publish(draft, copyName: "Exam 1.pdf", replacing: nil, uploading: nil)
        #expect(copy.headers == ["If-None-Match": "*"])
        #expect(try store.current("42") == nil)
        #expect(store.all() == [copy])
        try store.discard(copy)
        #expect(store.all().isEmpty)
    }

    @Test func earlierPUTCannotClearNewerEdits() throws {
        defer { clean() }
        let first = try store.publish(capture("A"), copyName: nil, replacing: nil, uploading: nil)
        try store.install(first)
        let second = try store.publish(capture("AB"), copyName: nil, replacing: first.id, uploading: first.id)
        try store.install(second)
        #expect(try Data(contentsOf: store.payload(first)) == Data("A".utf8))
        try store.finish(first, etag: "v2")
        let latest = try #require(try store.current("42"))
        #expect(latest.id == second.id)
        #expect(latest.headers == ["If-Match": "\"v2\""])
        #expect(try Data(contentsOf: cache) == Data("AB".utf8))
        #expect(!FileManager.default.fileExists(atPath: store.payload(first).path))
        #expect(store.all().count == 1)
    }

    @Test func retryFromStaleTransfersRowKeepsAcknowledgedETag() throws {
        defer { clean() }
        let first = try store.publish(capture("A"), copyName: nil, replacing: nil, uploading: nil)
        var row = try store.publish(capture("AB"), copyName: nil, replacing: first.id, uploading: first.id)
        row.failure = "timeout"
        row.retryAfter = .distantFuture
        try store.update(row)
        try store.finish(first, etag: "v2")
        #expect(row.etag == "v1")

        try store.retry(row)
        let latest = try #require(try store.current("42"))
        #expect(latest.id == row.id)
        #expect(latest.headers == ["If-Match": "\"v2\""])
        #expect(latest.failure == nil)
        #expect(latest.retryAfter == nil)
        #expect(try Data(contentsOf: store.payload(latest)) == Data("AB".utf8))
    }

    @Test func retryIgnoresSupersededRowsAndDrafts() throws {
        defer { clean() }
        let first = try store.publish(capture("A"), copyName: nil, replacing: nil, uploading: nil)
        var second = try store.publish(capture("AB"), copyName: nil, replacing: first.id, uploading: nil)
        second.failure = "conflict"
        try store.update(second)
        try store.retry(first)
        #expect(try store.current("42") == second)

        let draft = try capture("copy")
        try store.retry(draft)
        #expect(store.all().contains(draft))
        var copy = try store.publish(draft, copyName: "Exam 1.pdf", replacing: nil, uploading: nil)
        copy.failure = "timeout"
        try store.update(copy)
        try store.retry(copy)
        let queued = try #require(try store.queuedRevision(matching: copy))
        #expect(queued.headers == ["If-None-Match": "*"])
        #expect(queued.failure == nil)
        try store.discard(queued)
        try store.retry(copy)
        #expect(try store.queuedRevision(matching: copy) == nil)
        #expect(try store.current("42") == second)
    }

    @Test func lateFailureAndStaleDiscardDoNotTouchANewerRevision() throws {
        defer { clean() }
        var first = try store.publish(capture("A"), copyName: nil, replacing: nil, uploading: nil)
        let second = try store.publish(capture("AB"), copyName: nil, replacing: first.id, uploading: nil)
        first.failure = "timeout"
        try store.update(first)
        try store.discard(first)
        #expect(store.all() == [second])
        #expect(try Data(contentsOf: store.payload(second)) == Data("AB".utf8))
    }

    @Test func simultaneousEditorsPreserveBothRevisions() throws {
        defer { clean() }
        let a = try capture("A")
        let b = try capture("B")
        let edit = try store.publish(a, copyName: nil, replacing: nil, uploading: nil)
        #expect(throws: CocoaError.self) {
            _ = try store.publish(b, copyName: nil, replacing: nil, uploading: nil)
        }
        #expect(try store.current("42") == edit)
        #expect(store.all().contains(b))
        #expect(try Data(contentsOf: store.payload(b)) == Data("B".utf8))
    }

    @Test func sameNameDifferentDocumentsAndAccounts() throws {
        defer { clean() }
        let a = try store.publish(capture("A"), copyName: nil, replacing: nil, uploading: nil)
        let b = try store.publish(capture("B", ocId: "43"), copyName: nil, replacing: nil, uploading: nil)
        let other = NCPDFEditStore(domain: domain, account: "other")
        #expect(other.all().isEmpty)
        #expect(try other.current("42") == nil)
        #expect(try store.current("42") == a)
        #expect(try store.current("43") == b)
    }

    @Test func schedulingFindsInactiveAccountsAndRotatesBetweenReadyStores() throws {
        defer { clean() }
        let other = NCPDFEditStore(domain: domain, account: "other")
        let stores = [(account: "other", store: other), (account: "user", store: store)]
        let now = Date()
        let edit = try store.publish(capture("offline"), copyName: nil, replacing: nil, uploading: nil)
        let pending = try #require(NCPDFEditSync.nextUpload(in: stores, after: nil, at: now))
        #expect(pending.account == "user")
        #expect(pending.edit == edit)

        // Both accounts have the same document ID. A busy account cannot monopolize the queue.
        let draft = try other.capture(from: store.payload(edit), ocId: "42", fileName: "Exam.pdf",
                                      serverUrl: "https://other.invalid/files/", etag: "v3")
        #expect(NCPDFEditSync.nextUpload(in: stores, after: "user", at: now)?.edit == edit)
        var next = try other.publish(draft, copyName: nil, replacing: nil, uploading: nil)
        #expect(NCPDFEditSync.nextUpload(in: stores, after: "user", at: now)?.edit == next)
        #expect(NCPDFEditSync.nextUpload(in: stores, after: "other", at: now)?.edit == edit)

        next.failure = "timeout"
        next.retryAfter = now.addingTimeInterval(60)
        try other.update(next)
        #expect(NCPDFEditSync.nextUpload(in: stores, after: "user", at: now)?.edit == edit)
        #expect(NCPDFEditSync.nextUpload(in: stores, after: "user", at: now.addingTimeInterval(60))?.edit == next)
        #expect(NCPDFEditSync.nextUpload(in: [], after: "user", at: now) == nil)
    }

    @Test func retryDelayAndConflictSurviveRelaunch() throws {
        defer { clean() }
        var edit = try store.publish(capture("A", etag: "\"v1\""), copyName: nil, replacing: nil, uploading: nil)
        #expect(edit.headers == ["If-Match": "\"v1\""])
        edit.failure = "timeout"
        let due = Date().addingTimeInterval(60)
        edit.retryAfter = due
        try store.update(edit)
        let queued = try #require(store.all().first)
        #expect(!queued.isReady(at: due.addingTimeInterval(-1)))
        #expect(queued.isReady(at: due))
        edit.failure = "conflict"
        edit.retryAfter = nil
        try store.update(edit)
        let conflict = try #require(store.all().first)
        #expect(!conflict.isReady(at: .distantFuture))
        #expect(try Data(contentsOf: store.payload(conflict)) == Data("A".utf8))
    }

    @Test func discardRemovesOnlyTheMatchingWorkingCopy() throws {
        defer { clean() }
        let first = try store.publish(capture("ink"), copyName: nil, replacing: nil, uploading: nil)
        try store.install(first)
        try store.discard(first)
        #expect(!FileManager.default.fileExists(atPath: cache.path))
        let second = try store.publish(capture("more ink"), copyName: nil, replacing: nil, uploading: nil)
        try store.install(second)
        try Data("other version".utf8).write(to: cache)
        try store.discard(second)
        #expect(try Data(contentsOf: cache) == Data("other version".utf8))
        #expect(!NCPDFEditStore.protects("42", in: domain))
    }

    @Test func unsafeInputDoesNotReplaceTheWorkingCopy() throws {
        defer { clean() }
        let edit = try store.publish(capture("A", etag: ""), copyName: nil, replacing: nil, uploading: nil)
        #expect(edit.headers == nil)
        try store.install(edit)
        #expect(throws: CocoaError.self) { _ = try capture("") }
        #expect(throws: CocoaError.self) { _ = try capture("B", ocId: "../42") }
        try Data().write(to: store.payload(edit))
        #expect(throws: CocoaError.self) { try store.install(edit) }
        #expect(try Data(contentsOf: cache) == Data("A".utf8))
    }
}
