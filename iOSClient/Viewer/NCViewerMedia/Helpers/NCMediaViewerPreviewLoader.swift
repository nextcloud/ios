// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import UIKit
import NextcloudKit

/// Offline canvas data. Never reads the database, contacts a server or downloads media.
struct NCMediaViewerPreviewLoader: NCMediaViewerLoading {
    let imageURL: URL?

    func metadata(for ocId: String, account: String) async -> NCMediaViewerItem? { nil }
    func metadataForDetails(for metadata: NCMediaViewerItem) async -> NCMediaViewerItem { metadata }
    @MainActor
    func exif(for metadata: NCMediaViewerItem, completion: @escaping @MainActor @Sendable (NCExifData) -> Void) { completion(NCExifData()) }
    func localMediaURL(for metadata: NCMediaViewerItem) async -> URL? { nil }
    func previewURL(for metadata: NCMediaViewerItem, ext: String) async -> URL? { imageURL }
    func downloadMedia(for metadata: NCMediaViewerItem, onDownloadStarted: (@Sendable () async -> Void)?, onProgress: (@Sendable (Double) -> Void)?) async throws -> URL { throw URLError(.unsupportedURL) }
    func streamingURL(for metadata: NCMediaViewerItem) async -> URL? { nil }
    func localLivePhotoURL(for metadata: NCMediaViewerItem) async -> URL? { nil }
    func downloadLivePhotoMedia(for metadata: NCMediaViewerItem) async -> URL? { nil }
    func cancelDownload(for ocId: String) async { }
    func cancelLivePhotoMediaDownload(for metadata: NCMediaViewerItem) async { }
    func cancelAllDownloads() async { }
    func releaseOriginal(for metadata: NCMediaViewerItem, includingOriginal: Bool, includingLivePhotoCompanion: Bool) async { }

    func fileProviderStorageExists(for metadata: NCMediaViewerItem) -> Bool { false }
    func videoSubtitleTrack(for metadata: NCMediaViewerItem) -> Int? { nil }
    func videoAudioTrack(for metadata: NCMediaViewerItem) -> Int? { nil }
    func saveVideoSubtitleTrack(_ index: Int, for metadata: NCMediaViewerItem) { }
    func saveVideoAudioTrack(_ index: Int, for metadata: NCMediaViewerItem) { }

    @MainActor
    static func makeModel(classFile: String) -> NCMediaViewerModel {
        let types = [NKTypeClassFile.image.rawValue, NKTypeClassFile.audio.rawValue, NKTypeClassFile.video.rawValue]
        let selectedIndex = types.firstIndex(of: classFile) ?? 0
        let items = (0..<12).map { index -> NCMediaViewerItem in
            var metadata = NCMediaViewerItem()
            metadata.ocId = "canvas-media-\(index)"
            metadata.classFile = types[index % types.count]
            metadata.fileName = ["Waterfall.jpg", "Waterfall.m4a", "Waterfall.mp4"][index % types.count]
            metadata.fileNameView = metadata.fileName
            metadata.size = 3_200_000
            if metadata.classFile == NKTypeClassFile.image.rawValue {
                metadata.width = 3000
                metadata.height = 2002
            }
            return metadata
        }
        var imageURL: URL?
        if let data = UIImage(named: "testimage")?.jpegData(compressionQuality: 0.8) {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("nc-media-canvas.jpg")
            if (try? data.write(to: url, options: .atomic)) != nil { imageURL = url }
        }
        let model = NCMediaViewerModel(
            currentMetadata: items[selectedIndex], ocIds: items.map(\.ocId),
            account: "",
            loader: NCMediaViewerPreviewLoader(imageURL: imageURL)
        )
        for (index, metadata) in items.enumerated() {
            let page = model.pageModel(at: index)
            page?.metadata = metadata
            if metadata.classFile == NKTypeClassFile.audio.rawValue {
                page?.state = .audio(url: URL(fileURLWithPath: "/canvas-audio.m4a"), previewURL: imageURL)
            }
        }
        return model
    }
}
#endif
