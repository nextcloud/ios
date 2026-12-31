// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// The objects and scenes found on the device in the account's photos, one cover per
/// label as in the Tags view. Only the photos whose preview is already saved are analyzed.
struct MediaLabelsScreen: View {
    let account: String
    /// The date Media is sorted by, taken or last modified: the cover of a label follows it.
    let dateSort: NCMediaNetwork.DateSort
    /// The width of the window, which the tab bar is centered in; 0 when it is not known.
    let windowWidth: () -> CGFloat
    let onLabelClicked: (_ title: String, _ photos: [AlbumPhoto]) -> Void

    /// The found labels with the ids of their photos, the newest first.
    @State private var labels: [(name: String, ocIds: [String])] = []
    /// The cover of each label by photo id. Only these are read from the database to show the
    /// grid: reading every photo of the account takes seconds.
    @State private var covers: [String: AlbumPhoto] = [:]
    @State private var isLoading = true
    @State private var done = 0
    @State private var total = 0
    @State private var searchText = ""
    /// The labels' names in the app's language, translated on the device; English until then.
    @State private var names: [String: String] = [:]

    /// The language the app is shown in, as "it".
    private var language: String {
        Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en").languageCode?.identifier ?? "en"
    }

    /// The labels whose name contains the searched text, all of them when nothing is searched,
    /// under the names as shown and in their alphabetical order.
    private var shownLabels: [(name: String, ocIds: [String])] {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        // The English name still finds the label, as "kitchen" beside "cucina".
        let found = text.isEmpty ? labels : labels.filter {
            title($0.name).localizedCaseInsensitiveContains(text) || Self.englishTitle($0.name).localizedCaseInsensitiveContains(text)
        }
        // Labels a language has one name for, as "child" and "baby" in Italian, are shown as one.
        var ocIdsByTitle: [String: [String]] = [:]
        var merged = Set<String>()
        for label in found {
            let name = title(label.name)
            if ocIdsByTitle[name] != nil { merged.insert(name) }
            ocIdsByTitle[name, default: []].append(contentsOf: label.ocIds)
        }
        var shown: [(name: String, ocIds: [String])] = []
        for (name, ocIds) in ocIdsByTitle {
            guard merged.contains(name) else {
                shown.append((name: name, ocIds: ocIds))
                continue
            }
            // A photo can carry more than one of the merged labels.
            var seen = Set<String>()
            shown.append((name: name, ocIds: ocIds.filter { seen.insert($0).inserted }))
        }
        return shown.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        content
            .searchable(text: $searchText)
            .mediaLabelTranslation(labels: language == "en" ? [] : labels.map(\.name), names: names, language: language) { label, name in
                names[label] = name
                Task { await NCMediaLabelIndex.shared.addNames([label: name], language: language) }
            }
            .task { await load() }
            // Back from the photos of a label, where some may have been deleted.
            .onAppear { Task { await removeDeleted() } }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && labels.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_media_labels_analyzing_", comment: ""))
                } icon: {
                    Image(systemName: "sparkle.magnifyingglass")
                        .foregroundStyle(.tint)
                }
            } description: {
                if total > 0 {
                    ProgressView(value: Double(done), total: Double(total)) {
                        Text("\(done) / \(total)")
                    }
                    .padding(.horizontal, 40)
                }
            }
        } else if labels.isEmpty {
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_media_labels_empty_", comment: ""))
                } icon: {
                    Image(systemName: "sparkle.magnifyingglass")
                        .foregroundStyle(.tint)
                }
            } description: {
                Text(NSLocalizedString("_media_labels_empty_desc_", comment: ""))
            }
        } else {
            // Worked out once for both: it sorts and merges every label.
            let shown = shownLabels
            if shown.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else {
                grid(shown)
            }
        }
    }

    private func grid(_ shown: [(name: String, ocIds: [String])]) -> some View {
        GeometryReader { geometry in
            let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: geometry.size.width >= 600 ? 3 : 2)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(shown, id: \.name) { label in
                        Button {
                            Task { await open(label.name, ocIds: label.ocIds) }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        if let cover = label.ocIds.first.flatMap({ covers[$0] }) {
                                            PhotoGridItemView(photo: cover, showsMediaTypeIcon: false)
                                        }
                                    }
                                    .clipped()
                                    .cornerRadius(8)
                                Text(label.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text(String.localizedStringWithFormat(NSLocalizedString("_albums_list_photos_and_videos_count_", comment: ""), label.ocIds.count))
                                    .font(.system(size: 13))
                                    .foregroundColor(Color(UIColor.systemGray))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding()
            }
            // New photos are being analyzed behind the labels already known.
            .mediaAnalyzingBar(isShown: isLoading && total > 0,
                               text: "\(NSLocalizedString("_media_labels_analyzing_", comment: "")) \(done) / \(total)",
                               windowWidth: windowWidth)
        }
    }

    /// Vision's labels are English identifiers such as `christmas_tree`.
    private static func englishTitle(_ label: String) -> String {
        label.replacingOccurrences(of: "_", with: " ").capitalized
    }

    /// The label's translated name with a capital first letter, or its English name.
    private func title(_ label: String) -> String {
        guard let name = names[label], !name.isEmpty else { return Self.englishTitle(label) }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    private func load() async {
        isLoading = true
        done = 0
        total = 0
        defer { isLoading = false }

        // What is already known is shown at once, from the saved labels alone.
        names = await NCMediaLabelIndex.shared.names(language: language)
        await show(await NCMediaLabelIndex.shared.saved(account: account))

        // Behind it, every photo of the account is read and the new ones are analyzed.
        let metadatas = await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND classFile == %@ AND hasPreview == true", account, NKTypeClassFile.image.rawValue)
        )
        guard let first = metadatas.first, !Task.isCancelled else { return }
        // Built by hand: the file system helper would create a folder for every photo.
        let storage = NCUtilityFileSystem().getDocumentStorage(userId: first.userId, urlBase: first.urlBase)
        let photos = metadatas.map {
            NCMediaLabelIndex.Photo(ocId: $0.ocId, etag: $0.etag, date: dateSort.date(for: $0),
                                    previewPath: "\(storage)/\($0.ocId)/\($0.etag)\(NCGlobal.shared.previewExt512)")
        }
        let result = await NCMediaLabelIndex.shared.update(photos: photos, account: account) { done, total in
            Task { @MainActor in
                self.done = done
                self.total = total
            }
        }
        guard !Task.isCancelled else { return }
        await show(result)
    }

    /// Keeps the found labels; `shownLabels` puts them in the order they are shown in.
    private func show(_ result: [String: [String]]) async {
        // By number of photos: the order the names are translated in, most used first.
        labels = result.map { (name: $0.key, ocIds: $0.value) }.sorted { lhs, rhs in
            lhs.ocIds.count != rhs.ocIds.count ? lhs.ocIds.count > rhs.ocIds.count : lhs.name < rhs.name
        }
        // The newest photo of each label is its cover.
        let missing = Set(result.values.compactMap(\.first)).subtracting(covers.keys)
        for photo in await photos(ocIds: Array(missing)) {
            covers[photo.metadata.ocId] = photo
        }
    }

    /// Leaves out the photos deleted since the labels were shown, and the labels left without any.
    private func removeDeleted() async {
        let ocIds = Set(labels.flatMap(\.ocIds))
        guard !ocIds.isEmpty else { return }
        let existing = Set(await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND ocId IN %@ AND status != %d", account, Array(ocIds), NCGlobal.shared.metadataStatusWaitDelete)
        ).map(\.ocId))
        guard existing.count != ocIds.count else { return }
        let left = labels.map { ($0.name, $0.ocIds.filter(existing.contains)) }.filter { !$0.1.isEmpty }
        await show(Dictionary(uniqueKeysWithValues: left))
    }

    /// Opens the photos of a label, read from the database when it is clicked.
    private func open(_ title: String, ocIds: [String]) async {
        let found = await photos(ocIds: ocIds)
        onLabelClicked(title, found)
    }

    private func photos(ocIds: [String]) async -> [AlbumPhoto] {
        guard !ocIds.isEmpty else { return [] }
        return await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND ocId IN %@", account, ocIds)
        ).map { AlbumPhoto(metadata: $0) }
    }
}

extension View {
    /// A capsule above the tab bar that tells the photos are being analyzed behind what is shown;
    /// the screens of what is found on the device share it.
    func mediaAnalyzingBar(isShown: Bool, text: String, windowWidth: @escaping () -> CGFloat) -> some View {
        safeAreaInset(edge: .bottom) {
            if isShown {
                // Centered in the window as the tab bar below it, not in this view,
                // which is off center when the sidebar column is beside it.
                GeometryReader { bar in
                    let width = windowWidth()
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(text)
                            .font(.footnote)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .mediaLabelsGlassBackground()
                    .position(x: width > 0 ? width / 2 - bar.frame(in: .global).minX : bar.size.width / 2,
                              y: bar.size.height / 2)
                }
                .frame(height: 44)
            }
        }
    }
}

private extension View {
    /// Liquid Glass as the bars around it on iOS 26 and later; a blurred material before.
    @ViewBuilder
    func mediaLabelsGlassBackground() -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.regularMaterial, in: Capsule())
        }
    }
}
