// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Benjamin Eberhardt
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import NextcloudKit
import RealmSwift
import Testing
@testable import Nextcloud

@Suite("Offline browsing in Files")
struct NCFileProviderCacheTests {
    private let cache = NCFileProviderCache(session: NCSession.Session(
        account: "account", urlBase: "https://example.com", user: "user", userId: "user"), showHidden: false)

    private func makeRealm() throws -> Realm {
        try Realm(configuration: Realm.Configuration(
            inMemoryIdentifier: UUID().uuidString,
            objectTypes: [tableAccount.self, tableDirectory.self, tableLocalFile.self, tableMetadata.self, tableMetadataTag.self, NCKeyValue.self]))
    }

    private func row(_ id: String, _ name: String, under parent: String = "", directory: Bool = false) -> tableMetadata {
        let item = tableMetadata()
        item.account = cache.session.account
        item.serverUrl = cache.home + parent
        item.fileName = name
        item.fileNameView = name
        item.serverUrlFileName = item.serverUrl + "/" + name
        item.ocId = id
        item.directory = directory
        item.etag = "old"
        return item
    }

    private func pin(_ item: tableMetadata, in realm: Realm) throws {
        let local = tableLocalFile()
        local.ocId = item.ocId
        local.account = item.account
        local.offline = true
        try realm.write {
            realm.add(item)
            realm.add(local)
        }
    }

    private var root: tableMetadata {
        row("rootID", NextcloudKit.shared.nkCommonInstance.rootFileName, directory: true)
    }

    private func refresh(_ children: [tableMetadata], folder: tableMetadata? = nil, baseline: Realm? = nil, in realm: Realm) throws {
        let before = baseline ?? realm.freeze()
        var listing = NCFileProviderListing(account: cache.session.account, url: folder?.serverUrlFileName ?? cache.home)
        let accepted = listing.append(folder: folder ?? root, children: children, paginated: false, token: nil, total: nil)
        try #require(accepted)
        let applied = try realm.write { cache.apply(listing, baseline: before, in: realm) }
        try #require(applied)
    }

    @Test("An individual pin keeps the whole path navigable without parent records")
    func missingParents() throws {
        let realm = try makeRealm()
        let pdf = row("paper", "Exam.pdf", under: "/Course/Week 1")
        try pin(pdf, in: realm)
        try pin(row("another", "Second.pdf", under: "/Course/Week 1"), in: realm)
        let courses = cache.children(at: cache.home, in: realm)
        #expect(courses.count == 1)
        let course = try #require(courses.first)
        #expect(course.fileName == "Course")
        #expect(course.placeholder)
        #expect(cache.metadata(for: course.ocId, in: realm)?.serverUrlFileName == cache.home + "/Course")
        let week = try #require(cache.children(at: course.serverUrlFileName, in: realm).first)
        #expect(week.fileName == "Week 1")
        #expect(cache.parent(of: week, in: realm) == course.ocId)
        #expect(cache.parent(of: pdf, in: realm) == week.ocId)
        #expect(cache.children(at: week.serverUrlFileName, in: realm).count == 2)
        #expect(realm.objects(tableDirectory.self).isEmpty)
        #expect(realm.objects(tableMetadata.self).count == 2)
        try realm.write { realm.delete(realm.objects(tableLocalFile.self)) }
        #expect(cache.metadata(for: course.ocId, in: realm) == nil)
    }

    @Test("A real unpinned folder takes precedence even without a directory record")
    func realParent() throws {
        let realm = try makeRealm()
        let pdf = row("paper", "Exam.pdf", under: "/A")
        try pin(pdf, in: realm)
        try pin(row("sibling", "Other.pdf", under: "/AB/B"), in: realm)
        let folder = row("real", "A", directory: true)
        try realm.write { realm.add(folder) }
        #expect(cache.parent(of: pdf, in: realm) == "real")
        #expect(cache.children(at: cache.home, in: realm).filter { $0.fileName == "A" }.map(\.ocId) == ["real"])
        #expect(cache.children(at: folder.serverUrlFileName, in: realm).map(\.ocId) == ["paper"])
    }

    @Test("Pins cannot reveal another account, hidden paths or encrypted files")
    func visibility() throws {
        let realm = try makeRealm()
        let foreign = row("foreign", "File.pdf", under: "/Someone")
        foreign.account = "another"
        let encrypted = row("encrypted", "File.pdf", under: "/Secret")
        encrypted.e2eEncrypted = true
        try pin(foreign, in: realm)
        try pin(encrypted, in: realm)
        try pin(row("hidden", "File.pdf", under: "/Hidden/.private"), in: realm)
        try pin(row("outside", "File.pdf", under: "2/Other"), in: realm)
        #expect(cache.children(at: cache.home, in: realm).isEmpty)
        #expect(cache.metadata(for: "foreign", in: realm) == nil)
        #expect(cache.metadata(for: "encrypted", in: realm) == nil)
    }

    @Test("Pinning a folder also keeps its missing ancestors visible")
    func pinnedDirectory() throws {
        let realm = try makeRealm()
        let pin = tableDirectory()
        pin.account = cache.session.account
        pin.ocId = "pin"
        pin.serverUrl = cache.home + "/Course/Assignments"
        pin.offline = true
        try realm.write { realm.add(pin) }
        let course = try #require(cache.children(at: cache.home, in: realm).first)
        #expect(course.fileName == "Course")
        #expect(cache.children(at: course.serverUrlFileName, in: realm).map(\.fileName) == ["Assignments"])
        let excluded = row("private", "Course", directory: true)
        excluded.e2eEncrypted = true
        try realm.write { realm.add(excluded) }
        #expect(cache.children(at: cache.home, in: realm).isEmpty)
        #expect(cache.metadata(for: course.ocId, in: realm) == nil)
    }

    @Test("A validated empty response clears a stale listing, an empty or unrelated payload cannot")
    func emptyResponse() throws {
        let realm = try makeRealm()
        try realm.write { realm.add(row("stale", "Stale.pdf")) }
        let baseline = realm.freeze()
        for folder in [tableMetadata(), row("wrong", "Other", directory: true)] {
            var invalid = NCFileProviderListing(account: cache.session.account, url: cache.home)
            let accepted = invalid.append(folder: folder, children: [], paginated: false, token: nil, total: nil)
            #expect(!accepted)
            let applied = try realm.write { cache.apply(invalid, baseline: baseline, in: realm) }
            #expect(!applied)
            #expect(cache.children(at: cache.home, in: realm).count == 1)
        }
        var empty = NCFileProviderListing(account: cache.session.account, url: cache.home)
        let accepted = empty.append(folder: root, children: [], paginated: false, token: nil, total: nil)
        #expect(accepted)
        let applied = try realm.write { cache.apply(empty, baseline: baseline, in: realm) }
        #expect(applied)
        #expect(cache.children(at: cache.home, in: realm).isEmpty)
    }

    @Test("An interrupted listing leaves the old folder intact until all pages arrive")
    func paginatedRefresh() throws {
        let realm = try makeRealm()
        try realm.write { realm.add(row("old", "Old", directory: true)) }
        let baseline = realm.freeze()
        var listing = NCFileProviderListing(account: cache.session.account, url: cache.home)
        let hidden = row("hidden", ".private")
        let first = listing.append(folder: root, children: [hidden], paginated: true, token: "stable", total: "3")
        #expect(first)
        #expect(listing.offset == 2)
        #expect(!listing.complete)
        let partial = try realm.write { cache.apply(listing, baseline: baseline, in: realm) }
        #expect(!partial)
        #expect(cache.children(at: cache.home, in: realm).map(\.ocId) == ["old"])
        let last = listing.append(folder: tableMetadata(), children: [row("new", "New", directory: true)],
                                  paginated: true, token: nil, total: nil)
        #expect(last)
        #expect(listing.complete)
        #expect(listing.token == "stable")
        let result = try realm.write { cache.apply(listing, baseline: baseline, in: realm) }
        #expect(result)
        #expect(cache.children(at: cache.home, in: realm).map(\.ocId) == ["new"])
        #expect(realm.object(ofType: tableDirectory.self, forPrimaryKey: "new")?.serverUrl == cache.home + "/New")
    }

    @Test("A repeated, missing or replaced page cannot complete the listing")
    func invalidPage() {
        var listing = NCFileProviderListing(account: cache.session.account, url: cache.home)
        let first = listing.append(folder: root, children: [row("one", "One")], paginated: true, token: "stable", total: "3")
        #expect(first)
        for (page, token) in [([], "stable"), ([row("two", "Two")], "other"), ([row("one", "One")], "stable")] {
            var copy = listing
            let accepted = copy.append(folder: tableMetadata(), children: page, paginated: true, token: token, total: nil)
            #expect(!accepted)
            #expect(!copy.complete)
        }
    }

    @Test("Refreshing a renamed folder brings its cached children to the new path")
    func renamedFolder() throws {
        let realm = try makeRealm()
        let old = row("folder", "Old", directory: true)
        try realm.write { NCManageDatabase.writeDirectory(metadata: old, withEtag: true, in: realm) }
        try pin(row("paper", "Exam.pdf", under: "/Old"), in: realm)

        let renamed = row("folder", "New", directory: true)
        try refresh([renamed], in: realm)
        let child = row("paper", "Exam.pdf", under: "/New")
        let baseline = realm.freeze()
        let parent = try #require(realm.object(ofType: tableMetadata.self, forPrimaryKey: "folder"))
        try realm.write { parent.etag = "newer parent listing" }
        try refresh([child], folder: renamed, baseline: baseline, in: realm)

        #expect(parent.etag == "newer parent listing")
        #expect(cache.children(at: cache.home + "/Old", in: realm).isEmpty)
        #expect(cache.children(at: renamed.serverUrlFileName, in: realm).map(\.ocId) == ["paper"])
        #expect(cache.children(at: cache.home, in: realm).map(\.ocId) == ["folder"])
        #expect(cache.parent(of: child, in: realm) == "folder")
        #expect(realm.object(ofType: tableLocalFile.self, forPrimaryKey: "paper")?.offline == true)
    }

    @Test("A destination refresh can see a server move before the source refresh")
    func movedFile() throws {
        let realm = try makeRealm()
        let destination = row("destination", "B", directory: true)
        try realm.write {
            realm.add(destination.detachedCopy())
            realm.add(row("file", "Exam.pdf", under: "/A"))
        }
        let moved = row("file", "Exam.pdf", under: "/B")
        try refresh([moved], folder: destination, in: realm)
        try refresh([moved], folder: destination, in: realm)
        #expect(cache.children(at: cache.home + "/A", in: realm).isEmpty)
        #expect(cache.children(at: cache.home + "/B", in: realm).map(\.ocId) == ["file"])
    }

    @Test("A stale destination listing cannot move a local edit, a pending transfer or another account's item")
    func conflictingMoves() throws {
        let realm = try makeRealm()
        let local = row("local", "First.pdf", under: "/A")
        let pending = row("pending", "Second.pdf", under: "/A")
        pending.status = NCGlobal.shared.metadataStatusWaitUpload
        pending.session = "upload"
        let foreign = row("foreign", "Third.pdf", under: "/A")
        foreign.account = "other"
        let removed = row("removed", "Fourth.pdf", under: "/A")
        try realm.write { realm.add([local, pending, foreign, removed]) }
        let baseline = realm.freeze()
        try realm.write {
            local.serverUrl = cache.home + "/Local"
            local.serverUrlFileName = local.serverUrl + "/" + local.fileName
            realm.delete(removed)
        }
        try refresh([row("local", "First.pdf"), row("pending", "Second.pdf"),
                     row("foreign", "Third.pdf"), row("removed", "Fourth.pdf")], baseline: baseline, in: realm)
        #expect(local.serverUrl == cache.home + "/Local")
        #expect(pending.serverUrl == cache.home + "/A")
        #expect(pending.session == "upload")
        #expect(foreign.account == "other")
        #expect(realm.object(ofType: tableMetadata.self, forPrimaryKey: "removed") == nil)
    }

    @Test("An excluded item can become visible without discarding concurrent edits")
    func hiddenRename() throws {
        let realm = try makeRealm()
        let hidden = row("hidden", "Flagged.pdf")
        hidden.hidden = true
        let changed = row("changed", ".Pending.pdf")
        try realm.write { realm.add([row("dot", ".Exam.pdf"), hidden, changed]) }
        let baseline = realm.freeze()
        #expect(cache.children(at: cache.home, in: baseline).isEmpty)
        try realm.write { changed.etag = "new local revision" }
        try refresh([row("dot", "Exam.pdf"), row("hidden", "Flagged.pdf"), row("changed", "Pending.pdf")],
                    baseline: baseline, in: realm)
        let visible = cache.children(at: cache.home, in: realm)
        #expect(visible.map(\.fileName).sorted() == ["Exam.pdf", "Flagged.pdf"])
        #expect(changed.etag == "new local revision")
        #expect(changed.fileName == ".Pending.pdf")
    }

    @Test("An open Files location keeps resolving its own items when another account becomes active")
    func domainLookup() throws {
        let realm = try makeRealm()
        let first = tableAccount()
        first.account = cache.session.account
        first.userId = cache.session.userId
        first.urlBase = cache.session.urlBase
        first.active = true
        let second = tableAccount()
        second.account = "other"
        second.userId = "second"
        second.urlBase = first.urlBase
        try realm.write {
            realm.add([first, second])
            realm.add(row("paper", "Exam.pdf"))
        }
        let location = "user (example.com)"
        #expect(NCFileProviderCache.resolveSession(for: location, in: realm)?.account == first.account)
        try realm.write {
            first.active = false
            second.active = true
        }
        let other = try #require(NCFileProviderCache.resolveSession(for: "second (example.com)", in: realm))
        let original = try #require(NCFileProviderCache.resolveSession(for: location, in: realm))
        #expect(other.account == second.account)
        #expect(NCFileProviderCache(session: other, showHidden: false).metadata(for: "paper", in: realm) == nil)
        #expect(NCFileProviderCache(session: original, showHidden: false).metadata(for: "paper", in: realm)?.ocId == "paper")
        #expect(NCFileProviderCache.resolveSession(for: nil, in: realm)?.account == second.account)
        #expect(NCFileProviderCache.resolveSession(for: "user (different.example.com)", in: realm) == nil)
        try realm.write { realm.delete(first) }
        #expect(NCFileProviderCache.resolveSession(for: location, in: realm) == nil)
    }

    @Test("A user edit and a new local file survive an in-flight refresh")
    func concurrentEdits() throws {
        let realm = try makeRealm()
        let pdf = row("paper", "Exam.pdf")
        try pin(pdf, in: realm)
        let baseline = realm.freeze()
        var listing = NCFileProviderListing(account: cache.session.account, url: cache.home)
        let stale = pdf.detachedCopy()
        stale.etag = "server"
        let success = listing.append(folder: root, children: [stale], paginated: false, token: nil, total: nil)
        #expect(success)
        try realm.write {
            pdf.status = NCGlobal.shared.metadataStatusWaitUpload
            pdf.session = "upload"
            realm.add(row("local", "Other.pdf"))
        }
        let saved = try realm.write { cache.apply(listing, baseline: baseline, in: realm) }
        #expect(saved)
        #expect(pdf.etag == "old")
        #expect(pdf.session == "upload")
        #expect(realm.object(ofType: tableMetadata.self, forPrimaryKey: "local") != nil)
        #expect(realm.object(ofType: tableLocalFile.self, forPrimaryKey: "paper")?.offline == true)
    }
}
