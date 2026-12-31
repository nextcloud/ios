// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// The tags assigned to the user's images, as the Tags view of Nextcloud Photos on the web.
struct TagsScreen: View {
    let account: String
    let onTagClicked: (NKTag) -> Void

    @State private var tags: [NKTag] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        content
            // On every appearance, not once: back from the photos of a tag, some may have been deleted.
            .onAppear { Task { await load() } }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && tags.isEmpty {
            // The same message Media shows while it searches.
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_search_in_progress_", comment: ""))
                } icon: {
                    Image(systemName: "tag")
                        .foregroundStyle(.tint)
                }
            }
        } else if let errorMessage, tags.isEmpty {
            message(errorMessage, systemImage: "exclamationmark.triangle")
        } else if tags.isEmpty {
            message(NSLocalizedString("_tags_empty_", comment: ""),
                    description: NSLocalizedString("_tags_empty_desc_", comment: ""),
                    systemImage: "tag")
        } else {
            grid
        }
    }

    private var grid: some View {
        GeometryReader { geometry in
            let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: geometry.size.width >= 600 ? 3 : 2)
            ScrollView {
                LazyVGrid(columns: columns, spacing: 20) {
                    ForEach(tags, id: \.id) { tag in
                        Button {
                            onTagClicked(tag)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                TagGridItemView(tag: tag, account: account)
                                Text(tag.name)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                if let count = tag.filesAssigned {
                                    Text(String.localizedStringWithFormat(NSLocalizedString("_albums_list_photos_and_videos_count_", comment: ""), count))
                                        .font(.system(size: 13))
                                        .foregroundColor(Color(UIColor.systemGray))
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                }
                .padding()
            }
            .refreshable { await load() }
        }
    }

    /// A centered message that can be pulled down to load again.
    private func message(_ title: String, description: String? = nil, systemImage: String) -> some View {
        GeometryReader { proxy in
            ScrollView {
                ContentUnavailableView {
                    Label {
                        Text(title)
                    } icon: {
                        Image(systemName: systemImage)
                            .foregroundStyle(.tint)
                    }
                } description: {
                    if let description {
                        Text(description)
                    }
                }
                .frame(minHeight: proxy.size.height)
            }
            .refreshable { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            tags = sorted(try await AlbumsManager.shared.fetchImageTags(for: account))
            errorMessage = nil
        } catch {
            // The server's own text is in English and technical: log it, show a translated message.
            nkLog(error: "Tags could not be loaded: \((error as? NKError)?.errorDescription ?? error.localizedDescription)")
            errorMessage = NSLocalizedString("_albums_photos_error_msg_", comment: "")
        }
    }

    /// The tags with the most photos first, as the places.
    private func sorted(_ tags: [NKTag]) -> [NKTag] {
        tags.sorted {
            let lhs = $0.filesAssigned ?? 0, rhs = $1.filesAssigned ?? 0
            return lhs != rhs ? lhs > rhs : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
