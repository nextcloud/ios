// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Vision

/// What the photos show (kitchen, cat, car …), found on the device by Apple's Vision
/// framework in the previews that are already saved. Nothing is sent to a server.
///
/// The labels of each photo are kept in a JSON file per account, so a photo is analyzed only
/// once, and again when its etag changes. The index knows nothing about the database: it gets
/// the photos as plain values.
actor NCMediaLabelIndex {
    static let shared = NCMediaLabelIndex()

    /// A photo to analyze: where its saved preview is, if there is one.
    struct Photo: Sendable {
        let ocId: String
        let etag: String
        let date: Date
        let previewPath: String
    }

    private struct Entry: Codable {
        var etag: String
        var labels: [String]
        /// When the photo was taken, to show the newest first without asking the database.
        /// Missing in files saved before it was kept; `update` fills it in.
        var date: Date?
    }

    /// Vision gives every label a confidence from 0 to 1; below this the label is often wrong.
    static let minimumConfidence: Float = 0.5

    /// How many analyzed photos are saved at a time.
    static let saveInterval = 200

    /// Labels on so many photos that they are of no use to find one.
    static let genericLabels: Set<String> = [
        "structure", "people", "adult", "outdoor", "material", "wood_processed", "machine",
        "land", "liquid", "textile", "conveyance", "portal", "optical_equipment", "interior_room",
        "container", "tool", "housewares", "consumer_electronics", "decoration", "raw_glass"
    ]

    /// Labels between a precise one and its group, as "canine" between "dog" and "animal": they hold
    /// the same photos again under a name nobody looks for. Vision does not tell which label contains
    /// which, so they are listed by hand.
    static let redundantLabels: Set<String> = [
        "canine", "feline", "adult_cat", "mammal", "ungulates", "automobile", "engine_vehicle", "watercraft",
        "footwear", "headgear", "tableware", "water_body", "road_other", "string_instrument"
    ]

    private var entries: [String: [String: Entry]] = [:]
    private var names: [String: [String: String]] = [:]

    /// Analyzes the photos that are new or changed and have a saved preview, then returns the ids
    /// of the photos of each label, the newest first. `progress` gets how many of the photos to
    /// analyze are done.
    func update(photos: [Photo], account: String, progress: @Sendable (_ done: Int, _ total: Int) -> Void) -> [String: [String]] {
        let known = entries[account] ?? load(account: account)
        // The photos that are gone from the account are forgotten.
        let ids = Set(photos.map(\.ocId))
        var accountEntries = known.filter { ids.contains($0.key) }
        // The dates are kept up to date without analyzing the photo again.
        var datesChanged = false
        for photo in photos where accountEntries[photo.ocId] != nil && accountEntries[photo.ocId]?.date != photo.date {
            accountEntries[photo.ocId]?.date = photo.date
            datesChanged = true
        }

        let pending = photos.filter {
            accountEntries[$0.ocId]?.etag != $0.etag && FileManager.default.fileExists(atPath: $0.previewPath)
        }
        for (index, photo) in pending.enumerated() {
            if Task.isCancelled { break }
            if let labels = Self.labels(ofImageAt: photo.previewPath) {
                accountEntries[photo.ocId] = Entry(etag: photo.etag, labels: labels, date: photo.date)
            }
            if index % 20 == 0 {
                progress(index, pending.count)
            }
            // Saved along the way too: if the app is closed in the middle, only the last photos are analyzed again.
            if (index + 1) % Self.saveInterval == 0 {
                save(accountEntries, account: account)
            }
        }
        entries[account] = accountEntries
        if !pending.isEmpty || datesChanged || accountEntries.count != known.count {
            save(accountEntries, account: account)
        }

        // A changed photo that could not be analyzed again is left out: its labels are of the old picture.
        let etags = Dictionary(photos.map { ($0.ocId, $0.etag) }, uniquingKeysWith: { first, _ in first })
        let current = accountEntries.filter { etags[$0.key] == $0.value.etag }
        return Self.photosByLabel(current)
    }

    /// The ids of the photos of each label as saved, the newest first, without analyzing anything
    /// and without the database: what can be shown at once while `update` looks at the photos.
    func saved(account: String) -> [String: [String]] {
        let accountEntries = entries[account] ?? load(account: account)
        entries[account] = accountEntries
        return Self.photosByLabel(accountEntries)
    }

    private static func photosByLabel(_ entries: [String: Entry]) -> [String: [String]] {
        var result: [String: [String]] = [:]
        let newestFirst = entries.sorted { ($0.value.date ?? .distantPast, $0.key) > ($1.value.date ?? .distantPast, $1.key) }
        for (ocId, entry) in newestFirst {
            // Checked here too: labels saved before one was listed as generic or redundant stay hidden.
            for label in entry.labels where !genericLabels.contains(label) && !redundantLabels.contains(label) {
                result[label, default: []].append(ocId)
            }
        }
        return result
    }

    /// The labels Vision is confident about for an image, without the generic and the redundant ones; nil when the
    /// image could not be analyzed, as in the iOS Simulator, where this Vision model does not run.
    static func labels(ofImageAt path: String) -> [String]? {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(url: URL(fileURLWithPath: path))
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        return (request.results ?? [])
            .filter { $0.confidence >= minimumConfidence && !genericLabels.contains($0.identifier) && !redundantLabels.contains($0.identifier) }
            .map(\.identifier)
    }

    // MARK: - Names

    /// The names of the labels in a language such as "it", as far as they are translated.
    func names(language: String) -> [String: String] {
        if let known = names[language] { return known }
        var loaded: [String: String] = [:]
        if let data = try? Data(contentsOf: namesURL(language: language)) {
            loaded = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
        }
        names[language] = loaded
        return loaded
    }

    /// Keeps new translations of label names, so each label is translated only once.
    func addNames(_ translated: [String: String], language: String) {
        let merged = names(language: language).merging(translated) { _, new in new }
        names[language] = merged
        guard let data = try? JSONEncoder().encode(merged) else { return }
        try? data.write(to: namesURL(language: language), options: .atomic)
    }

    func namesURL(language: String) -> URL {
        URL(fileURLWithPath: NCUtilityFileSystem().directoryUserData).appendingPathComponent("mediaLabelNames-\(language).json")
    }

    // MARK: - Remove

    /// Forgets an account that is removed from the app: its labels, and the translated names,
    /// which tell what its photos show. The accounts that are left get their names translated again.
    func removeAccount(_ account: String) {
        entries[account] = nil
        names.removeAll()
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: fileURL(account: account))
        let directory = URL(fileURLWithPath: NCUtilityFileSystem().directoryUserData)
        for name in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasPrefix("mediaLabelNames-") {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// Forgets the labels and the translated names of every account, to start again from nothing.
    func removeAll() {
        entries.removeAll()
        names.removeAll()
        let fileManager = FileManager.default
        let directory = URL(fileURLWithPath: NCUtilityFileSystem().directoryUserData)
        for name in (try? fileManager.contentsOfDirectory(atPath: directory.path)) ?? [] where name.hasPrefix("mediaLabels-") || name.hasPrefix("mediaLabelNames-") {
            try? fileManager.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    // MARK: - File

    func fileURL(account: String) -> URL {
        let name = account.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? String($0) : "-" }.joined()
        return URL(fileURLWithPath: NCUtilityFileSystem().directoryUserData).appendingPathComponent("mediaLabels-\(name).json")
    }

    private func load(account: String) -> [String: Entry] {
        guard let data = try? Data(contentsOf: fileURL(account: account)) else { return [:] }
        return (try? JSONDecoder().decode([String: Entry].self, from: data)) ?? [:]
    }

    private func save(_ entries: [String: Entry], account: String) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL(account: account), options: .atomic)
    }
}
