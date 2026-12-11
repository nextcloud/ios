// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// A folder's cover: one of its photos, or a folder symbol until it loads.
struct PhotoFolderGridItemView: View {
    let folder: NKPhotoFolderItem
    let shared: Bool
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
                    Image(systemName: "folder.fill")
                        .font(.system(size: geo.size.width / 4))
                        .foregroundStyle(Color(NCBrandColor.shared.getElement(account: account)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.width)
            .clipped()
            .cornerRadius(8)
        }
        .aspectRatio(1, contentMode: .fit)
        .task(id: folder.etag ?? folder.fileId) {
            guard let metadata = await AlbumsManager.shared.folderCover(folder, shared: shared, account: account), metadata.hasPreview else { return }
            image = await PhotoGridItemView.loadPreview(for: AlbumPhoto(metadata: metadata), account: account)
        }
    }
}
