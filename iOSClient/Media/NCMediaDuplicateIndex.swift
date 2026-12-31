// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Accelerate
import Foundation
import Vision

/// Photos that look the same, found on the device by Apple's Vision framework
/// in the previews that are already saved. Nothing is sent to a server.
///
/// Comparing every photo with every other would take too long, so only the photos
/// taken in the same second are compared: a file uploaded twice keeps its capture date, whatever
/// its name and format. Photos whose files have the same size are compared too, whatever their
/// date: a picture without a capture date in it, such as a screenshot, gets the date its file
/// has on the server, and that differs between two uploads of the same file.
/// Vision then tells whether their pictures are the same.
///
/// The result is a suggestion, not a certainty: two shots of a burst are taken in the same second
/// and look almost the same. Nothing is deleted here.
///
/// Videos are left out: a preview shows one frame of them, too little to call two videos the same.
///
/// The picture of each compared photo is kept as a "feature print" in a file per account,
/// so a photo is analyzed only once, and again when its etag changes. The index knows nothing
/// about the database: it gets the photos as plain values.
actor NCMediaDuplicateIndex {
    static let shared = NCMediaDuplicateIndex()

    /// A photo to compare: when it was taken, how many bytes its file has (0 when unknown)
    /// and where its saved preview is, if there is one.
    struct Photo: Sendable {
        let ocId: String
        let etag: String
        let date: Date
        let size: Int64
        let previewPath: String
    }

    private struct Entry: Codable {
        var etag: String
        /// The numbers of the feature print, as Vision gives them.
        var featurePrint: Data
    }

    /// Two feature prints this close are shown as the same picture. Measured with Vision's second
    /// revision on previews of 512 pixels: the preview of a photo and of its JPEG conversion are
    /// 0.10 apart on average and at most 0.22, while two different photos are about 1.0 apart.
    static let maximumDistance: Float = 0.25

    /// How many analyzed photos are saved at a time. A feature print takes about 3 KB and the whole
    /// file is written again each time; what is not saved is analyzed again if the app is closed.
    static let saveInterval = 200

    private var entries: [String: [String: Entry]] = [:]

    /// What the last `update` did, in numbers and seconds, for the log.
    private(set) var lastUpdate = ""

    /// Analyzes the photos that share their second or their size with another one, then returns the ids of the
    /// photos that look the same, one array per picture. `progress` gets how many of the photos
    /// to analyze are done.
    func update(photos: [Photo], account: String, progress: @Sendable (_ done: Int, _ total: Int) -> Void) -> [[String]] {
        let known = entries[account] ?? load(account: account)
        let candidates = Self.candidates(photos)
        // Only the photos that still have another one to be compared with are kept.
        let ids = Set(candidates.joined().map(\.ocId))
        var accountEntries = known.filter { ids.contains($0.key) }

        let pending = candidates.joined().filter {
            accountEntries[$0.ocId]?.etag != $0.etag && FileManager.default.fileExists(atPath: $0.previewPath)
        }
        let start = Date()
        var analyzed = 0
        var tried = 0
        for (index, photo) in pending.enumerated() {
            if Task.isCancelled { break }
            tried += 1
            // A photo that could not be analyzed is tried again the next time: it may have failed
            // only because the app was no longer in front.
            if let featurePrint = Self.featurePrint(ofImageAt: photo.previewPath) {
                accountEntries[photo.ocId] = Entry(etag: photo.etag, featurePrint: featurePrint)
                analyzed += 1
            }
            if index % 20 == 0 {
                progress(index, pending.count)
            }
            // Saved along the way too: if the app is closed in the middle, only the last photos are analyzed again.
            if (index + 1) % Self.saveInterval == 0 {
                save(accountEntries, account: account)
            }
        }
        // Every photo is analyzed: what follows, saving and comparing, has no count to show.
        progress(pending.count, pending.count)
        entries[account] = accountEntries
        if !pending.isEmpty || accountEntries.count != known.count {
            save(accountEntries, account: account)
        }

        let analysis = Date().timeIntervalSince(start)
        // The largest set of photos to compare, for the log: photos without a capture date end up in one.
        let crowded = candidates.max { $0.count < $1.count }
        var crowdedPictures = 0
        var result: [[String]] = []
        defer {
            saveGroups(result, account: account)
            let crowdedDate: String = crowded?.first?.date.formatted(.iso8601) ?? "-"
            let comparison: TimeInterval = Date().timeIntervalSince(start) - analysis
            let parts: [String] = [
                "photos \(photos.count)",
                "to compare \(ids.count)",
                "most together \(crowded?.count ?? 0) (\(crowdedDate), pictures \(crowdedPictures))",
                "known \(known.count)",
                "to analyze \(pending.count)",
                "tried \(tried)",
                "analyzed \(analyzed)",
                "failed \(tried - analyzed)",
                "analysis \(String(format: "%.1f", analysis)) s",
                "comparison \(String(format: "%.1f", comparison)) s",
                "pictures \(result.count)"
            ]
            lastUpdate = parts.joined(separator: ", ")
        }
        for candidate in candidates {
            // A changed photo that could not be analyzed again is left out: its print is of the old picture.
            var prints: [String: [Float]] = [:]
            for photo in candidate {
                guard let entry = accountEntries[photo.ocId], entry.etag == photo.etag else { continue }
                prints[photo.ocId] = Self.numbers(entry.featurePrint)
            }
            let found = Self.groups(candidate.map(\.ocId), prints: prints)
            if candidate.first?.ocId == crowded?.first?.ocId {
                crowdedPictures = found.count
            }
            result.append(contentsOf: found)
        }
        return result
    }

    /// The photos that looked the same when they were last compared, without analyzing anything and
    /// without the database: what can be shown at once while `update` looks at the photos again.
    func saved(account: String) -> [[String]] {
        guard let data = try? Data(contentsOf: groupsURL(account: account)) else { return [] }
        return (try? PropertyListDecoder().decode([[String]].self, from: data)) ?? []
    }

    /// The photos to compare with each other, the set with the newest photo first: those taken in
    /// the same second and those whose files have the same size. The two are joined, so a photo
    /// is in one set only: three photos end up together when the first shares its second with the
    /// next and that one its size with the last.
    static func candidates(_ photos: [Photo]) -> [[Photo]] {
        // Each photo points to another one of its set, the first of a set to itself.
        var parent = Array(photos.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parent[index] != index {
                parent[index] = parent[parent[index]]
                index = parent[index]
            }
            return index
        }
        var bySecond: [Int: Int] = [:]
        var bySize: [Int64: Int] = [:]
        for (index, photo) in photos.enumerated() {
            let second = Int(photo.date.timeIntervalSince1970.rounded(.down))
            if let other = bySecond[second] {
                parent[root(index)] = root(other)
            } else {
                bySecond[second] = index
            }
            guard photo.size > 0 else { continue }
            if let other = bySize[photo.size] {
                parent[root(index)] = root(other)
            } else {
                bySize[photo.size] = index
            }
        }
        return Dictionary(grouping: photos.indices) { root($0) }.values
            .filter { $0.count > 1 }
            .map { $0.map { photos[$0] }.sorted { $0.ocId < $1.ocId } }
            .sorted { ($0.map(\.date).max() ?? .distantPast, $0[0].ocId) > ($1.map(\.date).max() ?? .distantPast, $1[0].ocId) }
    }

    /// Splits photos that are compared with each other into those that look the same. A photo belongs to a
    /// group when it is close enough to any photo of it; a photo close to none is left out, and so
    /// is one without a feature print.
    static func groups(_ ocIds: [String], prints: [String: [Float]], maximumDistance: Float = maximumDistance) -> [[String]] {
        var result: [[String]] = []
        var remaining = ocIds.filter { prints[$0] != nil }
        while let first = remaining.first {
            remaining.removeFirst()
            var group = [first]
            var index = 0
            // Grown from every photo added, so three copies end up together whatever their order.
            while index < group.count {
                guard let current = prints[group[index]] else { break }
                let close = remaining.filter { prints[$0].map { distance(current, $0) <= maximumDistance } ?? false }
                group.append(contentsOf: close)
                remaining.removeAll { close.contains($0) }
                index += 1
            }
            if group.count > 1 {
                result.append(group)
            }
        }
        return result
    }

    /// How far apart two feature prints are: 0 for the same picture, more the more they differ.
    /// Prints of different lengths come from different Vision revisions and cannot be compared.
    static func distance(_ lhs: [Float], _ rhs: [Float]) -> Float {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return .greatestFiniteMagnitude }
        // With Accelerate: photos without a capture date share one moment by the hundreds, and each
        // is compared with all the others.
        return vDSP.distanceSquared(lhs, rhs).squareRoot()
    }

    /// The feature print Vision makes of an image; nil when the image could not be analyzed,
    /// or when the print is not made of the numbers this index compares.
    static func featurePrint(ofImageAt path: String) -> Data? {
        let request = VNGenerateImageFeaturePrintRequest()
        let handler = VNImageRequestHandler(url: URL(fileURLWithPath: path))
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        guard let observation = request.results?.first, observation.elementType == .float else { return nil }
        return observation.data
    }

    private static func numbers(_ featurePrint: Data) -> [Float] {
        // Read one by one: the bytes of a decoded file are not always aligned for a Float.
        let size = MemoryLayout<Float>.size
        return featurePrint.withUnsafeBytes { buffer in
            (0..<buffer.count / size).map { buffer.loadUnaligned(fromByteOffset: $0 * size, as: Float.self) }
        }
    }

    // MARK: - Remove

    /// Forgets an account that is removed from the app.
    func removeAccount(_ account: String) {
        entries[account] = nil
        try? FileManager.default.removeItem(at: fileURL(account: account))
        try? FileManager.default.removeItem(at: groupsURL(account: account))
    }

    /// Forgets the feature prints of every account, to start again from nothing.
    func removeAll() {
        entries.removeAll()
        let fileManager = FileManager.default
        let directory = URL(fileURLWithPath: NCUtilityFileSystem().directoryUserData)
        for name in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasPrefix("mediaDuplicates-") {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    // MARK: - File

    private func fileURL(account: String) -> URL {
        let name = account.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        return URL(fileURLWithPath: NCUtilityFileSystem().directoryUserData).appendingPathComponent("mediaDuplicates-\(name).plist")
    }

    /// The result of the last comparison, kept apart from the feature prints: it is a few ids,
    /// read at once, while the prints take megabytes.
    func groupsURL(account: String) -> URL {
        fileURL(account: account).deletingPathExtension().appendingPathExtension("groups.plist")
    }

    private func saveGroups(_ groups: [[String]], account: String) {
        // A comparison that was stopped half way knows less than the one saved before it.
        guard !Task.isCancelled, let data = try? PropertyListEncoder().encode(groups) else { return }
        try? data.write(to: groupsURL(account: account), options: .atomic)
    }

    private func load(account: String) -> [String: Entry] {
        guard let data = try? Data(contentsOf: fileURL(account: account)) else { return [:] }
        return (try? PropertyListDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }

    private func save(_ entries: [String: Entry], account: String) {
        // A binary property list keeps the feature prints as they are; JSON would write them as text.
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(entries) else { return }
        try? data.write(to: fileURL(account: account), options: .atomic)
    }
}
