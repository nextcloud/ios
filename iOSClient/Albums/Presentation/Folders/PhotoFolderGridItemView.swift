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

    init(folder: NKPhotoFolderItem, shared: Bool, account: String) {
        self.folder = folder
        self.shared = shared
        self.account = account
        // A cover loaded before shows at once when the folder scrolls back into view.
        let key = AlbumsManager.shared.folderCoverKey(folder, shared: shared, account: account)
        _image = State(initialValue: NCImageCache.shared.getImageCache(key: key))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.width)
                        .clipped()
                        // The cover is a photo of the folder: the symbol tells the tile from a photo.
                        .overlay(alignment: .bottomLeading) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.5), radius: 2)
                                .padding(8)
                                .accessibilityHidden(true)
                        }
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
            let key = AlbumsManager.shared.folderCoverKey(folder, shared: shared, account: account)
            if let cached = NCImageCache.shared.getImageCache(key: key) {
                image = cached
                return
            }
            guard let metadata = await AlbumsManager.shared.folderCover(folder, shared: shared, account: account), metadata.hasPreview,
                  let preview = await PhotoGridItemView.loadPreview(for: AlbumPhoto(metadata: metadata), account: account) else { return }
            NCImageCache.shared.addImageCache(image: preview, key: key)
            image = preview
        }
    }
}
