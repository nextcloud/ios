// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// The places the server groups the user's geotagged photos into, named after the nearest city.
struct PlacesScreen: View {
    let account: String
    let onPlaceClicked: (Album) -> Void

    @State private var places: [Album] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    var body: some View {
        content
            // On every appearance, not once: back from the photos of a place, some may have been deleted.
            .onAppear { Task { await load() } }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading && places.isEmpty {
            // The same message Media shows while it searches.
            ContentUnavailableView {
                Label {
                    Text(NSLocalizedString("_search_in_progress_", comment: ""))
                } icon: {
                    Image(systemName: "mappin.and.ellipse")
                        .foregroundStyle(.tint)
                }
            }
        } else if let errorMessage, places.isEmpty {
            // Pull to refresh needs a scroll view, also when there is nothing to scroll.
            ScrollView {
                ContentUnavailableView {
                    Label {
                        Text(NSLocalizedString("_places_", comment: ""))
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.tint)
                    }
                } description: {
                    Text(errorMessage)
                }
            }
            .refreshable { await load() }
        } else if places.isEmpty {
            ScrollView {
                ContentUnavailableView {
                    Label {
                        Text(NSLocalizedString("_places_empty_", comment: ""))
                    } icon: {
                        Image(systemName: "mappin.and.ellipse")
                            .foregroundStyle(.tint)
                    }
                } description: {
                    Text(NSLocalizedString("_places_empty_desc_", comment: ""))
                }
            }
            .refreshable { await load() }
        } else {
            AlbumsGridView(albums: places, onAlbumClicked: onPlaceClicked)
                .refreshable { await load() }
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        // Show the saved places at once, also offline, then update them from the server.
        if places.isEmpty {
            places = sorted(NCManageDatabase.shared.getAlbums(account: account, places: true) ?? [])
        }
        do {
            places = sorted(try await AlbumsManager.shared.refreshPlaces(for: account))
            errorMessage = nil
        } catch {
            // The server's own text is in English and technical: log it, show a translated message.
            nkLog(error: "Places could not be loaded: \((error as? NKError)?.errorDescription ?? error.localizedDescription)")
            errorMessage = NSLocalizedString("_albums_photos_error_msg_", comment: "")
        }
    }

    /// The places with the most photos first.
    private func sorted(_ places: [Album]) -> [Album] {
        places.sorted {
            let lhs = $0.itemCount ?? 0, rhs = $1.itemCount ?? 0
            return lhs != rhs ? lhs > rhs : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }
}
