// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// A tag's cover: the photo the server picks for it, or a tag symbol until it loads.
struct TagGridItemView: View {
    let tag: NKTag
    let account: String

    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.width)
                        .clipped()
                } else {
                    Rectangle()
                        .fill(Color.gray.opacity(0.15))
                    Image(systemName: "tag.fill")
                        .font(.system(size: geo.size.width / 4))
                        .foregroundStyle(Color(NCBrandColor.shared.getElement(account: account)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.width)
            .clipped()
            .cornerRadius(8)
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: tag.referenceFileId) {
            guard let metadata = await AlbumsManager.shared.tagCover(tag, account: account), metadata.hasPreview else {
                // Not the cover of before, which may be a photo that was deleted.
                image = nil
                return
            }
            image = await PhotoGridItemView.loadPreview(for: AlbumPhoto(metadata: metadata), account: account)
        }
    }
}
