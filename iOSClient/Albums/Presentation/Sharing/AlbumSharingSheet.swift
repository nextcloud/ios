// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// Lets the owner choose who sees an album: people and groups found by search, and a public link.
struct AlbumSharingSheet: View {
    @StateObject private var viewModel: AlbumSharingViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var isSearching = false

    init(viewModel: AlbumSharingViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        NavigationStack {
            List {
                peopleSection
                publicLinkSection
            }
            .searchable(
                text: $viewModel.searchText,
                isPresented: $isSearching,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(NSLocalizedString("_albums_share_search_prompt_", comment: ""))
            )
            .searchSuggestions {
                ForEach(viewModel.suggestions, id: \.self) { collaborator in
                    Button {
                        viewModel.add(collaborator)
                        // Close the search so the toolbar shows Done again instead of the search's cancel button.
                        isSearching = false
                    } label: {
                        row(collaborator)
                    }
                    .tint(.primary)
                }
            }
            .disabled(viewModel.isSaving)
            .overlay {
                if viewModel.isSaving {
                    ProgressView()
                }
            }
            .navigationTitle(NSLocalizedString("_albums_share_album_title_", comment: ""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(NSLocalizedString("_done_", comment: "")) { dismiss() }
                }
            }
        }
    }

    private var peopleSection: some View {
        Section(NSLocalizedString("_albums_share_people_heading_", comment: "")) {
            if viewModel.people.isEmpty {
                Text(NSLocalizedString("_albums_share_no_people_", comment: ""))
                    .foregroundStyle(.secondary)
            }
            ForEach(viewModel.people, id: \.self) { collaborator in
                row(collaborator)
                    .swipeActions {
                        Button(NSLocalizedString("_remove_", comment: ""), role: .destructive) {
                            viewModel.remove(collaborator)
                        }
                    }
            }
        }
    }

    private var publicLinkSection: some View {
        Section {
            Toggle(
                NSLocalizedString("_albums_share_public_link_", comment: ""),
                isOn: Binding(get: { viewModel.hasPublicLink }, set: { viewModel.setPublicLink($0) })
            )
            if let url = viewModel.publicLinkURL {
                Text(url.absoluteString)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
                // The share sheet also offers Copy.
                ShareLink(item: url) {
                    Label(NSLocalizedString("_share_", comment: ""), systemImage: "square.and.arrow.up")
                }
            }
        } footer: {
            Text(NSLocalizedString("_albums_share_public_link_desc_", comment: ""))
        }
    }

    private func row(_ collaborator: NKPhotoAlbumCollaborator) -> some View {
        HStack(spacing: 12) {
            avatar(collaborator)
                .frame(width: 32, height: 32)
            VStack(alignment: .leading) {
                Text(collaborator.label.isEmpty ? collaborator.id : collaborator.label)
                if collaborator.kind == .group {
                    Text(NSLocalizedString("_albums_share_group_", comment: ""))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func avatar(_ collaborator: NKPhotoAlbumCollaborator) -> some View {
        if collaborator.kind == .group {
            Image(systemName: "person.2.circle.fill")
                .resizable()
                .foregroundStyle(.secondary)
        } else {
            Image(uiImage: NCUtility().loadUserImage(for: collaborator.id, displayName: collaborator.label, urlBase: viewModel.urlBase))
                .resizable()
                .clipShape(Circle())
        }
    }
}
