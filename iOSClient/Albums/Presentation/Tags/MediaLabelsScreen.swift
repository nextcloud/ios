// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// Prototype: the objects and scenes found on the device in the account's photos, one cover per
/// label as in the Tags view. Only the photos whose preview is already saved are analyzed.
struct MediaLabelsScreen: View {
    let account: String
    let onLabelClicked: (_ title: String, _ photos: [AlbumPhoto]) -> Void

    @State private var labels: [(name: String, photos: [AlbumPhoto])] = []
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

    /// The English text of the labels still to translate; none when the app is in English.
    private var untranslated: [String: String] {
        guard language != "en" else { return [:] }
        var texts: [String: String] = [:]
        for label in labels where names[label.name] == nil {
            texts[label.name] = Self.englishTitle(label.name).lowercased()
        }
        return texts
    }

    /// The labels whose name contains the searched text; all of them when nothing is searched.
    private var shownLabels: [(name: String, photos: [AlbumPhoto])] {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return labels }
        // The English name still finds the label, as "kitchen" beside "cucina".
        return labels.filter {
            title($0.name).localizedCaseInsensitiveContains(text) || Self.englishTitle($0.name).localizedCaseInsensitiveContains(text)
        }
    }

    var body: some View {
        content
            .searchable(text: $searchText)
            .mediaLabelTranslation(texts: untranslated, language: language) { translated in
                names.merge(translated) { _, new in new }
                Task { await NCMediaLabelIndex.shared.addNames(translated, language: language) }
            }
            .task { await load() }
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
        } else if shownLabels.isEmpty {
            ContentUnavailableView.search(text: searchText)
        } else {
            grid
        }
    }

    private var grid: some View {
        GeometryReader { geometry in
            let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: geometry.size.width >= 600 ? 3 : 2)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(shownLabels, id: \.name) { label in
                        Button {
                            onLabelClicked(title(label.name), label.photos)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.clear
                                    .aspectRatio(1, contentMode: .fit)
                                    .overlay {
                                        if let cover = label.photos.first {
                                            PhotoGridItemView(photo: cover, showsMediaTypeIcon: false)
                                        }
                                    }
                                    .clipped()
                                    .cornerRadius(8)
                                Text(title(label.name))
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text(String.localizedStringWithFormat(NSLocalizedString("_albums_list_photos_and_videos_count_", comment: ""), label.photos.count))
                                    .font(.system(size: 13))
                                    .foregroundColor(Color(UIColor.systemGray))
                                    .lineLimit(1)
                            }
                        }
                    }
                }
                .padding()
            }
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
        defer { isLoading = false }

        let metadatas = await NCManageDatabase.shared.getMetadatasAsync(
            predicate: NSPredicate(format: "account == %@ AND classFile == %@ AND hasPreview == true", account, NKTypeClassFile.image.rawValue)
        )
        guard let first = metadatas.first else { return }
        names = await NCMediaLabelIndex.shared.names(language: language)
        // Built by hand: the file system helper would create a folder for every photo.
        let storage = NCUtilityFileSystem().getDocumentStorage(userId: first.userId, urlBase: first.urlBase)
        let photos = metadatas.map {
            NCMediaLabelIndex.Photo(ocId: $0.ocId, etag: $0.etag, previewPath: "\(storage)/\($0.ocId)/\($0.etag)\(NCGlobal.shared.previewExt512)")
        }
        let result = await NCMediaLabelIndex.shared.update(photos: photos, account: account) { done, total in
            Task { @MainActor in
                self.done = done
                self.total = total
            }
        }
        guard !Task.isCancelled else { return }

        let byId = Dictionary(metadatas.map { ($0.ocId, $0) }, uniquingKeysWith: { first, _ in first })
        var found: [(name: String, photos: [AlbumPhoto])] = []
        for (name, ocIds) in result {
            // The newest photo first: it is the cover.
            let newestFirst: [tableMetadata] = ocIds.compactMap { byId[$0] }
                .sorted { $0.date.compare($1.date as Date) == .orderedDescending }
            found.append((name: name, photos: newestFirst.map { AlbumPhoto(metadata: $0) }))
        }
        found.sort { lhs, rhs in
            lhs.photos.count != rhs.photos.count ? lhs.photos.count > rhs.photos.count : lhs.name < rhs.name
        }
        labels = found
    }
}
