// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// Prototype: the objects and scenes found on the device in the account's photos, one cover per
/// label as in the Tags view. Only the photos whose preview is already saved are analyzed.
struct MediaLabelsScreen: View {
    let account: String
    /// The width of the window, which the tab bar is centered in; 0 when it is not known.
    let windowWidth: () -> CGFloat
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

    /// The labels whose name contains the searched text, all of them when nothing is searched,
    /// under the names as shown and in their alphabetical order.
    private var shownLabels: [(name: String, photos: [AlbumPhoto])] {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        // The English name still finds the label, as "kitchen" beside "cucina".
        let found = text.isEmpty ? labels : labels.filter {
            title($0.name).localizedCaseInsensitiveContains(text) || Self.englishTitle($0.name).localizedCaseInsensitiveContains(text)
        }
        // Labels a language has one name for, as "child" and "baby" in Italian, are shown as one.
        var photosByTitle: [String: [AlbumPhoto]] = [:]
        var merged = Set<String>()
        for label in found {
            let name = title(label.name)
            if photosByTitle[name] != nil { merged.insert(name) }
            photosByTitle[name, default: []].append(contentsOf: label.photos)
        }
        var shown: [(name: String, photos: [AlbumPhoto])] = []
        for (name, photos) in photosByTitle {
            guard merged.contains(name) else {
                shown.append((name: name, photos: photos))
                continue
            }
            // A photo can carry more than one of the merged labels; the newest stays first, as the cover.
            var seen = Set<String>()
            let unique = photos.filter { seen.insert($0.id).inserted }
                .sorted { $0.metadata.date.compare($1.metadata.date as Date) == .orderedDescending }
            shown.append((name: name, photos: unique))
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

    private func grid(_ shown: [(name: String, photos: [AlbumPhoto])]) -> some View {
        GeometryReader { geometry in
            let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: geometry.size.width >= 600 ? 3 : 2)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(shown, id: \.name) { label in
                        Button {
                            onLabelClicked(label.name, label.photos)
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
                                Text(label.name)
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
            .safeAreaInset(edge: .bottom) {
                // New photos are being analyzed behind the labels already known.
                if isLoading, total > 0 {
                    // Centered in the window as the tab bar below it, not in this view,
                    // which is off center when the sidebar column is beside it.
                    GeometryReader { bar in
                        let width = windowWidth()
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("\(NSLocalizedString("_media_labels_analyzing_", comment: "")) \(done) / \(total)")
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
        let byId = Dictionary(metadatas.map { ($0.ocId, $0) }, uniquingKeysWith: { first, _ in first })

        // What is already known is shown at once; the new photos are analyzed behind it.
        show(await NCMediaLabelIndex.shared.saved(photos: photos, account: account), metadatas: byId)
        let result = await NCMediaLabelIndex.shared.update(photos: photos, account: account) { done, total in
            Task { @MainActor in
                self.done = done
                self.total = total
            }
        }
        guard !Task.isCancelled else { return }
        show(result, metadatas: byId)
    }

    /// Keeps the found labels with their photos; `shownLabels` puts them in the order they are shown in.
    private func show(_ result: [String: [String]], metadatas: [String: tableMetadata]) {
        var found: [(name: String, photos: [AlbumPhoto])] = []
        for (name, ocIds) in result {
            // The newest photo first: it is the cover.
            let newestFirst: [tableMetadata] = ocIds.compactMap { metadatas[$0] }
                .sorted { $0.date.compare($1.date as Date) == .orderedDescending }
            found.append((name: name, photos: newestFirst.map { AlbumPhoto(metadata: $0) }))
        }
        // By number of photos: the order the names are translated in, most used first.
        found.sort { lhs, rhs in
            lhs.photos.count != rhs.photos.count ? lhs.photos.count > rhs.photos.count : lhs.name < rhs.name
        }
        labels = found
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
