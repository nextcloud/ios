// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Benjamin Eberhardt
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Darwin
import Foundation

/// A cache revision is immutable while a PUT can still be reading it. The small JSON
/// record is the commit point. Replacing it atomically also coalesces offline saves.
struct NCPDFEditStore: Sendable {
    struct Edit: Codable, Equatable, Sendable {
        enum Intent: String, Codable { case draft, overwrite, copy }

        let id: UUID
        let ocId: String
        let serverUrl: String
        let fileName: String
        let size: Int64
        let created: Date
        var etag: String
        var intent: Intent = .draft
        var destination: String
        var failure: String?
        var retryAfter: Date?

        var headers: [String: String]? {
            switch intent {
            case .draft: return nil
            case .copy: return ["If-None-Match": "*"]
            case .overwrite:
                let value = etag.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                guard !value.isEmpty, value != "*", !value.hasPrefix("W/"),
                      !value.contains("\""), !value.contains("\n"), !value.contains("\r") else { return nil }
                return ["If-Match": "\"\(value)\""]
            }
        }

        func isReady(at date: Date) -> Bool {
            intent != .draft && (failure == nil || retryAfter.map { $0 <= date } == true)
        }
    }

    private static let folder = ".pdf-edits"
    private let domain: URL
    private let root: URL

    init(domain: URL, account: String) {
        self.domain = domain
        root = domain.appendingPathComponent(Self.folder, isDirectory: true)
            .appendingPathComponent(Self.key(account), isDirectory: true)
    }

    private static func key(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func validComponent(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    private func pointer(_ ocId: String) -> URL {
        root.appendingPathComponent(Self.key(ocId) + ".json")
    }

    private func record(_ edit: Edit) -> URL {
        edit.intent == .overwrite ? pointer(edit.ocId) : root.appendingPathComponent(edit.id.uuidString + ".json")
    }

    func payload(_ edit: Edit) -> URL {
        root.appendingPathComponent(edit.id.uuidString, isDirectory: true).appendingPathComponent(edit.fileName)
    }

    private func read(_ url: URL) throws -> Edit {
        let edit = try JSONDecoder().decode(Edit.self, from: Data(contentsOf: url))
        guard Self.validComponent(edit.fileName), Self.validComponent(edit.ocId),
              Self.validComponent(edit.destination), record(edit).lastPathComponent == url.lastPathComponent else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return edit
    }

    func current(_ ocId: String) throws -> Edit? {
        do {
            return try read(pointer(ocId))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func all() -> [Edit] {
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        let entries = files.filter { $0.pathExtension == "json" }.compactMap { try? read($0) }
        // A crash between publishing the overwrite and unlinking the draft may leave both.
        let published = Set(entries.filter { $0.intent == .overwrite }.map(\.id))
        return entries.filter { $0.intent != .draft || !published.contains($0.id) }.sorted { $0.created < $1.created }
    }

    static func protects(_ ocId: String, in domain: URL) -> Bool {
        let manager = FileManager.default
        let folder = domain.appendingPathComponent(Self.folder)
        guard manager.fileExists(atPath: folder.path) else { return false }
        let name = key(ocId) + ".json"
        guard let accounts = try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return true }
        return accounts.contains { manager.fileExists(atPath: $0.appendingPathComponent(name).path) }
    }

    static func hasPendingEdits(in provider: URL) -> Bool {
        let manager = FileManager.default
        guard let domains = try? manager.contentsOfDirectory(at: provider, includingPropertiesForKeys: nil) else { return true }
        for domain in domains {
            let folder = domain.appendingPathComponent(Self.folder)
            guard manager.fileExists(atPath: folder.path) else { continue }
            guard let files = manager.enumerator(at: folder, includingPropertiesForKeys: nil) else { return true }
            for case let file as URL in files where file.pathExtension == "json" { return true }
        }
        return false
    }

    /// Settings can suspend after its initial check while a second window saves.
    /// Never remove a domain or its journal, even if it appeared empty on entry.
    /// Full application reset still removes the entire provider separately.
    static func clearProviderCache(in provider: URL) throws {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let domains = try manager.contentsOfDirectory(at: provider, includingPropertiesForKeys: Array(keys))
        for domain in domains {
            let values = try domain.resourceValues(forKeys: keys)
            // Only descend into known domain directories. Do not follow links or
            // recursively delete an unrecognized entry at the provider root.
            guard values.isDirectory == true, values.isSymbolicLink == false else { continue }
            let items = try manager.contentsOfDirectory(at: domain, includingPropertiesForKeys: nil)
            for item in items where item.lastPathComponent != folder {
                guard !protects(item.lastPathComponent, in: domain) else { continue }
                do {
                    try manager.removeItem(at: item)
                } catch let error as CocoaError where error.code == .fileNoSuchFile {
                    // A concurrent transfer already removed this cache entry.
                    continue
                }
            }
        }
    }

    private func write(_ edit: Edit) throws {
        try JSONEncoder().encode(edit).write(to: record(edit), options: .atomic)
    }

    /// Quick Look owns its callback URL. Import it before returning to UIKit.
    func capture(from source: URL, ocId: String, fileName: String, serverUrl: String, etag: String) throws -> Edit {
        guard Self.validComponent(fileName), Self.validComponent(ocId), !serverUrl.isEmpty,
              let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let edit = Edit(id: UUID(), ocId: ocId, serverUrl: serverUrl, fileName: fileName,
                        size: Int64(size), created: Date(), etag: etag, destination: fileName)
        let file = payload(edit)
        let manager = FileManager.default
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try manager.copyItem(at: source, to: file)
            try write(edit)
        } catch {
            try? manager.removeItem(at: file.deletingLastPathComponent())
            throw error
        }
        return edit
    }

    /// The ordinary provider path remains the working file. Install a copy atomically:
    /// a subsequent download or truncation must never modify the pending PUT body.
    func install(_ edit: Edit) throws {
        let directory = domain.appendingPathComponent(edit.ocId, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(edit.fileName)
        // copyItem can clone files on APFS. Rename within the same cache directory
        // so neither PDFKit nor the File Provider can observe a partially written PDF.
        let sibling = directory.appendingPathComponent("." + UUID().uuidString)
        let source = payload(edit)
        guard let size = try source.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              size > 0, Int64(size) == edit.size else { throw CocoaError(.fileReadCorruptFile) }
        defer { try? FileManager.default.removeItem(at: sibling) }
        try FileManager.default.copyItem(at: source, to: sibling)
        guard Darwin.rename(sibling.path, destination.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    /// Called only after the user chooses a save action. A draft can never sync by itself.
    func publish(_ draft: Edit, copyName: String?, replacing parent: UUID?, uploading: UUID?) throws -> Edit {
        guard draft.intent == .draft, try read(record(draft)) == draft else { throw CocoaError(.fileReadCorruptFile) }
        var edit = draft
        if let copyName {
            guard Self.validComponent(copyName), copyName != edit.fileName else { throw CocoaError(.fileWriteInvalidFileName) }
            edit.destination = copyName
            edit.intent = .copy
            try write(edit)
            return edit
        }

        let previous = try current(draft.ocId)
        // Do not silently overwrite a different scene's more recent save.
        guard previous?.id == parent else { throw CocoaError(.fileWriteFileExists) }
        if let previous { edit.etag = previous.etag }
        edit.intent = .overwrite
        try write(edit)
        try? FileManager.default.removeItem(at: record(draft))
        if let previous, previous.id != uploading { release(previous) }
        return edit
    }

    func release(_ edit: Edit) {
        try? FileManager.default.removeItem(at: payload(edit).deletingLastPathComponent())
    }

    /// Only explicit, confirmed discard can evict an unacknowledged working copy.
    func discard(_ edit: Edit) throws {
        guard try read(record(edit)) == edit else { return }
        if edit.intent == .overwrite {
            let path = domain.appendingPathComponent(edit.ocId).appendingPathComponent(edit.fileName)
            if FileManager.default.contentsEqual(atPath: path.path, andPath: payload(edit).path) {
                try FileManager.default.removeItem(at: path)
            }
        }
        try remove(edit)
    }

    func remove(_ edit: Edit) throws {
        guard try read(record(edit)).id == edit.id else { return }
        if edit.intent == .overwrite {
            var draft = edit
            draft.intent = .draft
            try? FileManager.default.removeItem(at: record(draft))
        }
        try FileManager.default.removeItem(at: record(edit))
        release(edit)
    }

    func update(_ edit: Edit) throws {
        guard try read(record(edit)).id == edit.id else { return }
        try write(edit)
    }

    /// The Transfers list can lag a completed upload. Use the row only to identify
    /// the revision; the journal may already contain a newer server precondition.
    func queuedRevision(matching edit: Edit) throws -> Edit? {
        guard edit.intent != .draft else { return nil }
        do {
            let latest = try read(record(edit))
            guard latest.id == edit.id, latest.intent == edit.intent else { return nil }
            return latest
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            // The user discarded it or the server acknowledged it during the scan.
            return nil
        }
    }

    func retry(_ edit: Edit) throws {
        guard var latest = try queuedRevision(matching: edit) else { return }
        latest.failure = nil
        latest.retryAfter = nil
        try write(latest)
    }

    /// An older successful upload advances the precondition of a newer save.
    /// It must never remove the new save or copy the old bytes back into the viewer.
    func finish(_ sent: Edit, etag: String) throws {
        if sent.intent == .overwrite, var latest = try current(sent.ocId), latest.id != sent.id {
            latest.etag = etag
            try update(latest)
            release(sent)
        } else {
            try remove(sent)
        }
    }
}
