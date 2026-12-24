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
            objectTypes: [tableDirectory.self, tableLocalFile.self, tableMetadata.self, tableMetadataTag.self, NCKeyValue.self]))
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
        let previous = NCFileProviderCache.snapshot(cache.children(at: cache.home, in: realm.freeze()))
        for folder in [tableMetadata(), row("wrong", "Other", directory: true)] {
            var invalid = NCFileProviderListing(account: cache.session.account, url: cache.home)
            let accepted = invalid.append(folder: folder, children: [], paginated: false, token: nil, total: nil)
            #expect(!accepted)
            let applied = try realm.write { cache.apply(invalid, replacing: previous, in: realm) }
            #expect(!applied)
            #expect(cache.children(at: cache.home, in: realm).count == 1)
        }
        var empty = NCFileProviderListing(account: cache.session.account, url: cache.home)
        let accepted = empty.append(folder: root, children: [], paginated: false, token: nil, total: nil)
        #expect(accepted)
        let applied = try realm.write { cache.apply(empty, replacing: previous, in: realm) }
        #expect(applied)
        #expect(cache.children(at: cache.home, in: realm).isEmpty)
    }

    @Test("An interrupted listing leaves the old folder intact until all pages arrive")
    func paginatedRefresh() throws {
        let realm = try makeRealm()
        try realm.write { realm.add(row("old", "Old", directory: true)) }
        let previous = NCFileProviderCache.snapshot(cache.children(at: cache.home, in: realm))
        var listing = NCFileProviderListing(account: cache.session.account, url: cache.home)
        let hidden = row("hidden", ".private")
        let first = listing.append(folder: root, children: [hidden], paginated: true, token: "stable", total: "3")
        #expect(first)
        #expect(listing.offset == 2)
        #expect(!listing.complete)
        let partial = try realm.write { cache.apply(listing, replacing: previous, in: realm) }
        #expect(!partial)
        #expect(cache.children(at: cache.home, in: realm).map(\.ocId) == ["old"])
        let last = listing.append(folder: tableMetadata(), children: [row("new", "New", directory: true)],
                                  paginated: true, token: nil, total: nil)
        #expect(last)
        #expect(listing.complete)
        #expect(listing.token == "stable")
        let result = try realm.write { cache.apply(listing, replacing: previous, in: realm) }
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

    @Test("A user edit and a new local file survive an in-flight refresh")
    func concurrentEdits() throws {
        let realm = try makeRealm()
        let pdf = row("paper", "Exam.pdf")
        try pin(pdf, in: realm)
        let previous = NCFileProviderCache.snapshot(cache.children(at: cache.home, in: realm))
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
        let saved = try realm.write { cache.apply(listing, replacing: previous, in: realm) }
        #expect(saved)
        #expect(pdf.etag == "old")
        #expect(pdf.session == "upload")
        #expect(realm.object(ofType: tableMetadata.self, forPrimaryKey: "local") != nil)
        #expect(realm.object(ofType: tableLocalFile.self, forPrimaryKey: "paper")?.offline == true)
    }
}
