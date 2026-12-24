// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Benjamin Eberhardt
// SPDX-License-Identifier: GPL-3.0-or-later

import Alamofire
import Foundation
import NextcloudKit
import RealmSwift

extension NCPDFEditStore {
    init?(account: String, userId: String, urlBase: String) {
        guard !account.isEmpty, !userId.isEmpty else { return nil }
        let path = NCUtilityFileSystem().getDocumentStorage(userId: userId, urlBase: urlBase)
        guard !path.isEmpty else { return nil }
        self.init(domain: URL(fileURLWithPath: path, isDirectory: true), account: account)
    }

    init?(_ metadata: tableMetadata) {
        self.init(account: metadata.account, userId: metadata.userId, urlBase: metadata.urlBase)
    }

    static func pending(_ metadata: tableMetadata) -> URL? {
        guard metadata.isPDF, !metadata.e2eEncrypted, let store = Self(metadata),
              let edit = try? store.current(metadata.ocId) else { return nil }
        return store.payload(edit)
    }
}

/// Serializes local publication and acknowledgements. Network requests do not hold
/// the editor open. A suspended process leaves the same record for the next launch.
@MainActor
final class NCPDFEditSync {
    static let shared = NCPDFEditSync()
    private(set) var uploading: UUID?
    private var isScheduling = false
    private var lastAccount: String?
    private var confirmed: [UUID: String] = [:]

    func save(_ captured: NCPDFEditStore.Edit, metadata: tableMetadata, replacing opened: UUID?, copyName: String?) throws {
        guard let store = NCPDFEditStore(metadata) else { throw CocoaError(.fileNoSuchFile) }
        var draft = captured
        var parent = opened
        if let opened, let confirmedTag = confirmed[opened], try store.current(metadata.ocId) == nil {
            // The previous PUT finished while the user was still annotating its revision.
            draft.etag = confirmedTag
            try store.update(draft)
            parent = nil
        }
        let edit = try store.publish(draft, copyName: copyName, replacing: parent, uploading: uploading)
        if edit.intent == .overwrite {
            do {
                try store.install(edit)
            } catch {
                // Publication succeeded. The pinned revision remains available in Transfers.
                fail(edit, store: store, message: error.localizedDescription)
                Task { await reload(edit.serverUrl, remote: false) }
                throw error
            }
        }
        Task {
            await reload(edit.serverUrl, remote: false)
            schedule()
        }
    }

    func retry(_ edit: NCPDFEditStore.Edit, account: String) {
        guard edit.intent != .draft, uploading != edit.id, let store = store(for: account) else { return }
        do {
            try store.retry(edit)
            schedule()
        } catch {
            nkLog(error: "Could not retry the PDF upload: \(error)")
        }
    }

    private func store(for account: String) -> NCPDFEditStore? {
        let session = NCSession.shared.getSession(account: account)
        guard session.account == account else { return nil }
        return NCPDFEditStore(account: account, userId: session.userId, urlBase: session.urlBase)
    }

    /// Rotate between accounts, preserving the order of ready revisions within each.
    nonisolated static func nextUpload(in stores: [(account: String, store: NCPDFEditStore)],
                                       after lastAccount: String?,
                                       at date: Date) -> (account: String, edit: NCPDFEditStore.Edit)? {
        let start = stores.firstIndex { $0.account == lastAccount }.map { $0 + 1 } ?? 0
        for offset in stores.indices {
            let (account, store) = stores[(start + offset) % stores.count]
            if let edit = store.all().first(where: { $0.isReady(at: date) }) {
                return (account, edit)
            }
        }
        return nil
    }

    func schedule() {
        let networking = NCNetworking.shared
        guard !isScheduling, networking.isOnline else { return }
        isScheduling = true
        Task {
            defer {
                uploading = nil
                isScheduling = false
            }
            guard let accounts = await NCManageDatabase.shared.getAccountsAsync() else { return }
            let stores = accounts.compactMap { account -> (account: String, store: NCPDFEditStore)? in
                guard networking.noServerErrorAccount(account), let store = self.store(for: account) else { return nil }
                return (account, store)
            }
            guard !stores.isEmpty else { return }
            let previous = lastAccount
            let candidate = await Task.detached(priority: .utility) {
                Self.nextUpload(in: stores, after: previous, at: Date())
            }.value

            // A new save, discard or logout can race the off-main journal scan.
            guard let candidate, networking.isOnline, networking.noServerErrorAccount(candidate.account),
                  let store = store(for: candidate.account),
                  let edit = try? store.queuedRevision(matching: candidate.edit),
                  edit.isReady(at: Date()) else { return }
            lastAccount = candidate.account
            uploading = edit.id
            await send(edit, store: store, account: candidate.account)
        }
    }

    private func send(_ edit: NCPDFEditStore.Edit, store: NCPDFEditStore, account: String) async {
        let database = NCManageDatabase.shared
        guard let headers = edit.headers,
              let metadata = await database.getMetadataFromOcIdAsync(edit.ocId),
              metadata.account == account, metadata.serverUrl == edit.serverUrl,
              metadata.fileNameView == edit.fileName, metadata.isModifiableWithQuickLook,
              metadata.isPDF, edit.intent == .copy || !metadata.lock,
              let size = try? store.payload(edit).resourceValues(forKeys: [.fileSizeKey]).fileSize,
              Int64(size) == edit.size, size > 0 else {
            fail(edit, store: store, message: NSLocalizedString("_pdf_edit_review_", comment: ""))
            return
        }

        let target = NCUtilityFileSystem().createServerUrl(serverUrl: edit.serverUrl, fileName: edit.destination)
        // The metadata lookup suspends. A newer edit may have replaced this one in the meantime.
        if edit.intent == .overwrite {
            guard let current = try? store.current(edit.ocId) else { return }
            guard current.id == edit.id else {
                store.release(edit)
                return
            }
        }
        guard NCNetworking.shared.isOnline, NCNetworking.shared.noServerErrorAccount(account),
              NCSession.shared.getSession(account: account).account == account else { return }
        let result = await NextcloudKit.shared.uploadAsync(
            serverUrlFileName: target,
            fileNameLocalPath: store.payload(edit).path,
            account: account,
            options: NKRequestOptions(customHeader: headers, queue: .global(qos: .utility))
        )
        let response = result.response?.response
        let status = response?.statusCode ?? 0
        guard result.error == .success, [200, 201, 204].contains(status) else {
            let transient = status == 0 || [408, 423, 429].contains(status) || status >= 500
            let message = status == 412 ? NSLocalizedString("_pdf_edit_conflict_", comment: "") : result.error.errorDescription
            fail(edit, store: store, message: message, retry: transient)
            return
        }

        let tag = response?.value(forHTTPHeaderField: "OC-ETag") ?? response?.value(forHTTPHeaderField: "ETag")
        let etag = tag?.trimmingCharacters(in: CharacterSet(charactersIn: "\"")) ?? ""
        guard !etag.isEmpty else {
            fail(edit, store: store, message: NSLocalizedString("_pdf_edit_review_", comment: ""))
            return
        }
        do {
            if edit.intent == .overwrite {
                // Recheck after the await. A second save can supersede this transfer.
                let current = try store.current(edit.ocId)
                guard let current else {
                    store.release(edit)
                    return
                }
                if current.id == edit.id {
                    try store.install(edit)
                }
                if confirmed.count >= 128 { confirmed.removeAll() }
                confirmed[edit.id] = etag
                database.recordPDFUpload(account: account, edit: edit, etag: etag)
            }
            try store.finish(edit, etag: etag)
            await reload(edit.serverUrl, remote: true)
        } catch {
            fail(edit, store: store, message: error.localizedDescription)
        }
    }

    private func fail(_ sent: NCPDFEditStore.Edit, store: NCPDFEditStore, message: String, retry: Bool = false) {
        do {
            if sent.intent == .overwrite, let current = try store.current(sent.ocId), current.id != sent.id {
                store.release(sent)
                return
            }
            var failed = sent
            failed.failure = message
            failed.retryAfter = retry ? Date().addingTimeInterval(60) : nil
            try store.update(failed)
        } catch {
            nkLog(error: "Could not update the PDF transfer: \(error)")
        }
    }

    private func reload(_ folder: String, remote: Bool) async {
        await NCNetworking.shared.transferDispatcher.notifyAllDelegatesAsync { delegate in
            delegate.transferReloadDataSource(serverUrl: folder, requestData: remote, status: nil)
        }
    }
}

private extension NCManageDatabase {
    /// Update only the confirmed server fields, preserving offline status and any unrelated session.
    func recordPDFUpload(account: String, edit: NCPDFEditStore.Edit, etag: String) {
        core.performRealmWrite { realm in
            guard let metadata = realm.object(ofType: tableMetadata.self, forPrimaryKey: edit.ocId),
                  metadata.account == account, metadata.serverUrl == edit.serverUrl,
                  metadata.fileNameView == edit.fileName else { return }
            if metadata.etag == edit.etag || metadata.etag == etag {
                metadata.size = edit.size
                metadata.etag = etag
            }
            let local = realm.object(ofType: tableLocalFile.self, forPrimaryKey: edit.ocId) ?? tableLocalFile()
            local.account = account
            local.ocId = edit.ocId
            local.etag = etag
            local.fileName = edit.fileName
            local.lastOpeningDate = NSDate()
            if local.realm == nil { realm.add(local) }
        }
    }
}
