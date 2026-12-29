// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Keeps the smallest thumbnail of every photo of a media library in one file, so a grid can show a
/// picture for a cell at once, while it scrolls, without opening a file per photo.
///
/// Opening a file costs far more than reading a few KB from one that is already open: with a file per
/// thumbnail a fast scroll through a dense grid stutters. Here every thumbnail is appended to `thumbnails.data`,
/// and `thumbnails.index` records where each one is. The index is read once and kept in memory; a read is
/// then one lookup and one `pread`.
///
/// The type knows nothing about the app: no database, no account, no image type. A thumbnail is the bytes
/// of an encoded image, found by the `id` of the photo and a `version` (the etag) that changes when the
/// photo does. That keeps it usable from a library shared by more than one app.
///
/// It is a cache: `thumbnail(id:version:)` returns nil for anything missing or damaged, and the caller
/// stores the thumbnail again. A thumbnail stored for a new `version` replaces the old one in the index; the
/// old bytes stay in the file until `removeAll()`.
final class NCMediaThumbnailStore: @unchecked Sendable {
    private struct Entry {
        let version: String
        let offset: UInt64
        let length: Int
    }

    /// First bytes of the index file. Change it when the format of either file changes: older files are then dropped.
    private static let indexHeader = Data("NCTHUMB1".utf8)
    /// Bytes of an index record before its two strings: their lengths, then the offset and length of the thumbnail.
    private static let recordPrefixLength = 2 + 2 + 8 + 4

    private let lock = NSLock()
    private let dataURL: URL
    private let indexURL: URL
    private var entries: [String: Entry] = [:]
    private var dataDescriptor: Int32 = -1
    private var indexDescriptor: Int32 = -1
    private var dataSize: UInt64 = 0

    /// Opens the store kept in `directory`, creating the directory and the files when they are missing.
    /// Reads the whole index: about 60 bytes for each thumbnail.
    init(directory: URL) {
        dataURL = directory.appendingPathComponent("thumbnails.data")
        indexURL = directory.appendingPathComponent("thumbnails.index")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        open()
    }

    deinit {
        close()
    }

    /// Number of thumbnails stored.
    var count: Int {
        lock.withLock { entries.count }
    }

    /// Whether the thumbnail of this `version` of the photo is stored.
    func contains(id: String, version: String) -> Bool {
        lock.withLock { entries[id]?.version == version }
    }

    /// The stored thumbnail of this `version` of the photo, or nil. Fast enough for the main thread.
    func thumbnail(id: String, version: String) -> Data? {
        lock.withLock {
            guard let entry = entries[id], entry.version == version, dataDescriptor >= 0 else {
                return nil
            }
            var data = Data(count: entry.length)
            let read = data.withUnsafeMutableBytes { pread(dataDescriptor, $0.baseAddress, entry.length, off_t(entry.offset)) }

            return read == entry.length ? data : nil
        }
    }

    /// Stores the thumbnail of this `version` of the photo, in place of the one of any other version.
    func store(_ thumbnail: Data, id: String, version: String) {
        let idBytes = Data(id.utf8)
        let versionBytes = Data(version.utf8)

        guard !thumbnail.isEmpty, thumbnail.count <= Int(UInt32.max),
              idBytes.count <= Int(UInt16.max), versionBytes.count <= Int(UInt16.max) else {
            return
        }

        lock.withLock {
            guard dataDescriptor >= 0, indexDescriptor >= 0, entries[id]?.version != version else {
                return
            }
            let offset = dataSize
            let written = thumbnail.withUnsafeBytes { pwrite(dataDescriptor, $0.baseAddress, thumbnail.count, off_t(offset)) }
            guard written == thumbnail.count else {
                return
            }
            dataSize += UInt64(thumbnail.count)

            // The index comes second: a record never points at bytes that were not written.
            var record = Data(capacity: Self.recordPrefixLength + idBytes.count + versionBytes.count)
            Self.append(UInt16(idBytes.count), to: &record)
            Self.append(UInt16(versionBytes.count), to: &record)
            Self.append(offset, to: &record)
            Self.append(UInt32(thumbnail.count), to: &record)
            record.append(idBytes)
            record.append(versionBytes)

            let recorded = record.withUnsafeBytes { write(indexDescriptor, $0.baseAddress, record.count) }
            guard recorded == record.count else {
                return
            }
            entries[id] = Entry(version: version, offset: offset, length: thumbnail.count)
        }
    }

    /// Removes every thumbnail and frees the disk space.
    func removeAll() {
        lock.withLock {
            close()
            try? FileManager.default.removeItem(at: dataURL)
            try? FileManager.default.removeItem(at: indexURL)
            open()
        }
    }

    // MARK: - Files

    /// Opens both files and loads the index. Call it with the lock held, or from `init`.
    private func open() {
        entries = [:]

        var index = (try? Data(contentsOf: indexURL)) ?? Data()
        if !index.starts(with: Self.indexHeader) {
            // No store yet, or one of another format: start empty.
            try? FileManager.default.removeItem(at: dataURL)
            try? Self.indexHeader.write(to: indexURL)
            index = Self.indexHeader
        }

        dataDescriptor = Darwin.open(dataURL.path, O_RDWR | O_CREAT, 0o644)
        indexDescriptor = Darwin.open(indexURL.path, O_WRONLY | O_APPEND)
        dataSize = dataDescriptor >= 0 ? UInt64(max(0, lseek(dataDescriptor, 0, SEEK_END))) : 0

        loadEntries(from: index)
    }

    private func close() {
        if dataDescriptor >= 0 { Darwin.close(dataDescriptor) }
        if indexDescriptor >= 0 { Darwin.close(indexDescriptor) }
        dataDescriptor = -1
        indexDescriptor = -1
    }

    /// Reads the records of the index. A later record for the same photo replaces an earlier one.
    /// It stops at a record cut short and skips one that points past the end of the data file:
    /// both are what a crash between two writes leaves behind.
    private func loadEntries(from index: Data) {
        index.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var position = Self.indexHeader.count

            while position + Self.recordPrefixLength <= bytes.count {
                let idLength = Int(bytes.loadUnaligned(fromByteOffset: position, as: UInt16.self).littleEndian)
                let versionLength = Int(bytes.loadUnaligned(fromByteOffset: position + 2, as: UInt16.self).littleEndian)
                let offset = bytes.loadUnaligned(fromByteOffset: position + 4, as: UInt64.self).littleEndian
                let length = Int(bytes.loadUnaligned(fromByteOffset: position + 12, as: UInt32.self).littleEndian)
                let idStart = position + Self.recordPrefixLength
                let end = idStart + idLength + versionLength

                guard end <= bytes.count else {
                    return
                }
                position = end

                guard offset <= dataSize, UInt64(length) <= dataSize - offset else {
                    continue
                }
                guard let id = String(bytes: bytes[idStart..<idStart + idLength], encoding: .utf8),
                      let version = String(bytes: bytes[idStart + idLength..<end], encoding: .utf8) else {
                    continue
                }
                entries[id] = Entry(version: version, offset: offset, length: length)
            }
        }
    }

    private static func append<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }
}
