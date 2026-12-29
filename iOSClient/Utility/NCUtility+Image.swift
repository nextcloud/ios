// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2023 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import NextcloudKit
import PDFKit
import Accelerate
import CoreMedia
import Photos

extension NCUtility {
    func loadImage(named imageName: String,
                   colors: [UIColor]? = nil,
                   size: CGFloat? = nil,
                   useTypeIconFile: Bool = false,
                   systemNameWeight: UIImage.SymbolWeight = .regular,
                   account: String? = nil) -> UIImage {
        var image: UIImage?

        if useTypeIconFile {
            switch imageName {
            case NKTypeIconFile.audio.rawValue: image = UIImage(systemName: "waveform", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            case NKTypeIconFile.code.rawValue: image = UIImage(systemName: "ellipsis.curlybraces", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            case NKTypeIconFile.compress.rawValue: image = UIImage(systemName: "doc.zipper", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            case NKTypeIconFile.directory.rawValue:
                let folder = UIImage(named: "folder")!
                image = folder.image(color: NCBrandColor.shared.getElement(account: account), size: size ?? folder.size.width)
            case NKTypeIconFile.document.rawValue: image = UIImage(systemName: "doc.richtext", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.documentIconColor]))
            case NKTypeIconFile.image.rawValue: image = UIImage(systemName: "photo", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            case NKTypeIconFile.video.rawValue: image = UIImage(systemName: "video", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            case NKTypeIconFile.pdf.rawValue: image = UIImage(named: "file_pdf")!
            case NKTypeIconFile.ppt.rawValue: image = UIImage(systemName: "play.rectangle", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.presentationIconColor]))
            case NKTypeIconFile.txt.rawValue: image = UIImage(systemName: "doc.text", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            case NKTypeIconFile.url.rawValue: image = UIImage(systemName: "network", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            case NKTypeIconFile.xls.rawValue: image = UIImage(systemName: "tablecells", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.spreadsheetIconColor]))
            case NKTypeIconFile.draw.rawValue: image = UIImage(systemName: "pencil.and.scribble", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            default: image = UIImage(systemName: "doc", withConfiguration: UIImage.SymbolConfiguration(weight: .thin))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: [NCBrandColor.shared.iconImageColor2]))
            }
        }

        if let image { return image }

        // SF IMAGE
        if let colors {
            image = UIImage(systemName: imageName, withConfiguration: UIImage.SymbolConfiguration(weight: systemNameWeight))?.applyingSymbolConfiguration(UIImage.SymbolConfiguration(paletteColors: colors))
        } else {
            image = UIImage(systemName: imageName, withConfiguration: UIImage.SymbolConfiguration(weight: systemNameWeight))
        }

        if let image { return image }

        // IMAGES
        if let color = colors?.first, let size {
            image = UIImage(named: imageName)?.image(color: color, size: size)
        } else if let color = colors?.first, size == nil {
            image = UIImage(named: imageName)?.image(color: color, size: 50)
        } else if colors == nil, size == nil {
            image = UIImage(named: imageName)?.resizeImage(size: CGSize(width: 50, height: 50))
        } else if colors == nil, let size {
            image = UIImage(named: imageName)?.resizeImage(size: CGSize(width: size, height: size))
        }
        if let image { return image }

        // NO IMAGES FOUND
        if let color = colors?.first, let size {
            return UIImage(systemName: "doc")!.image(color: color, size: size)
        } else {
            return UIImage(systemName: "doc")!
        }
    }

    func loadUserImage(for user: String, displayName: String?, urlBase: String) -> UIImage {
        let fileName = NCSession.shared.getFileName(urlBase: urlBase, user: user)
        let fileNameLocalPath = utilityFileSystem.createServerUrl(serverUrl: utilityFileSystem.directoryUserData, fileName: fileName)

        if var localImage = UIImage(contentsOfFile: fileNameLocalPath) {
            let rect = CGRect(x: 0, y: 0, width: 30, height: 30)
            UIGraphicsBeginImageContextWithOptions(rect.size, false, 3.0)
            UIBezierPath(roundedRect: rect, cornerRadius: rect.size.height).addClip()
            localImage.draw(in: rect)
            localImage = UIGraphicsGetImageFromCurrentImageContext() ?? localImage
            UIGraphicsEndImageContext()
            return localImage
        } else if let displayName, !displayName.isEmpty, let avatarImg = createAvatar(displayName: displayName, size: 30) {
            return avatarImg
        } else {
            return loadImage(named: "person.crop.circle", colors: [NCBrandColor.shared.iconImageColor])
        }
    }

    func imageFromVideo(url: URL, at time: TimeInterval) -> UIImage? {
        let asset = AVURLAsset(url: url)
        let assetIG = AVAssetImageGenerator(asset: asset)

        assetIG.appliesPreferredTrackTransform = true
        assetIG.apertureMode = AVAssetImageGenerator.ApertureMode.encodedPixels

        let cmTime = CMTime(seconds: time, preferredTimescale: 60)
        let thumbnailImageRef: CGImage
        do {
            thumbnailImageRef = try assetIG.copyCGImage(at: cmTime, actualTime: nil)
        } catch let error {
            print("Error: \(error)")
            return nil
        }

        return UIImage(cgImage: thumbnailImageRef)
    }

    func createImageFileFrom(metadata: tableMetadata) {
        if metadata.classFile != NKTypeClassFile.image.rawValue, metadata.classFile != NKTypeClassFile.video.rawValue { return }
        var image: UIImage?
        let fileNamePath = utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId,
                                                                             fileName: metadata.fileNameView,
                                                                             userId: metadata.userId,
                                                                             urlBase: metadata.urlBase)

        if image == nil {
            if metadata.classFile == NKTypeClassFile.image.rawValue {
                image = UIImage(contentsOfFile: fileNamePath)
            } else if metadata.classFile == NKTypeClassFile.video.rawValue {
                let videoPath = NSTemporaryDirectory() + "tempvideo.mp4"
                utilityFileSystem.linkItem(atPath: fileNamePath, toPath: videoPath)
                image = imageFromVideo(url: URL(fileURLWithPath: videoPath), at: 0)
            }
        }

        guard let image else { return }

        createImageStandard(ocId: metadata.ocId, etag: metadata.etag, image: image, userId: metadata.userId, urlBase: metadata.urlBase)
    }

    @discardableResult
    func createImageFileFrom(data: Data, metadata: tableMetadata, ext: String? = nil) -> UIImage? {
        return createImageFileFrom(data: data, ocId: metadata.ocId, etag: metadata.etag, ext: ext, userId: metadata.userId, urlBase: metadata.urlBase)
    }

    @discardableResult
    func createImageFileFrom(data: Data,
                             ocId: String,
                             etag: String,
                             ext: String? = nil,
                             userId: String,
                             urlBase: String) -> UIImage? {
        guard let image = UIImage(data: data) else {
            return nil
        }
        let fileNamePath1024 = self.utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId,
                                                                                           etag: etag,
                                                                                           ext: global.previewExt1024,
                                                                                           userId: userId,
                                                                                           urlBase: urlBase)

        do {
            try data.write(to: URL(fileURLWithPath: fileNamePath1024), options: .atomic)
        } catch { }

        return createImageStandard(ocId: ocId, etag: etag, image: image, ext: ext, userId: userId, urlBase: urlBase)
    }

    @discardableResult
    private func createImageStandard(ocId: String,
                                     etag: String,
                                     image: UIImage,
                                     ext: String? = nil,
                                     userId: String,
                                     urlBase: String) -> UIImage? {
        let extList = [global.previewExt1024, global.previewExt512, global.previewExt256]
        let size = [global.size1024, global.size512, global.size256]
        let compressionQuality = [0.5, 0.6, 0.7]
        var imageExt: UIImage?

        for i in extList.indices {
            if utilityFileSystem.fileProviderStorageImageExists(ocId, etag: etag, ext: extList[i], userId: userId, urlBase: urlBase) {
                if ext == extList[i] {
                    imageExt = UIImage(contentsOfFile: self.utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId, etag: etag, ext: extList[i], userId: userId, urlBase: urlBase))
                }
            } else {
                if let image = image.resizeImage(size: size[i]),
                   let data = image.jpegData(compressionQuality: compressionQuality[i]) {
                    do {
                        let fileNamePath = utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId, etag: etag, ext: extList[i], userId: userId, urlBase: urlBase)
                        try data.write(to: URL(fileURLWithPath: fileNamePath))

                        if ext == extList[i] {
                            imageExt = image
                        }
                    } catch { }
                }
            }
        }

        for small in global.previewSmallSizes {
            let fileNamePath = utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId, etag: etag, ext: small.ext, userId: userId, urlBase: urlBase)
            let exists = utilityFileSystem.fileProviderStorageImageExists(ocId, etag: etag, ext: small.ext, userId: userId, urlBase: urlBase)
            let imageSmall = exists ? nil : createImageSmall(image: image, shortSide: small.shortSide, fileNamePath: fileNamePath)

            if ext == small.ext {
                imageExt = imageSmall ?? UIImage(contentsOfFile: fileNamePath)
            }
        }

        return imageExt
    }

    /// Writes a small preview of `image` to `fileNamePath` and returns it.
    ///
    /// The bigger previews fit inside a square, so the short side of a 4:3 photo at 256 px is only 192 px.
    /// A small preview fills a square cell instead: its short side is `shortSide` pixels, so the cell does not
    /// have to stretch it. The long side stops at twice that, so a panorama stays a small file.
    private func createImageSmall(image: UIImage, shortSide: CGFloat, fileNamePath: String) -> UIImage? {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard width > 0, height > 0 else {
            return nil
        }
        let ratio = min(shortSide / min(width, height), shortSide * 2 / max(width, height))
        let size = CGSize(width: (width * ratio).rounded(), height: (height * ratio).rounded())

        guard let imageSmall = image.resizeImage(size: size, isAspectRation: false),
              let data = imageSmall.jpegData(compressionQuality: 0.7) else {
            return nil
        }
        // Atomic: two cells can ask for the same small preview at once.
        try? data.write(to: URL(fileURLWithPath: fileNamePath), options: .atomic)

        return imageSmall
    }

    /// Returns the stored preview of size `ext`, or nil when there is none.
    ///
    /// A small preview (`NCGlobal.previewSmallSizes`) that is missing is made from the 256 px one and stored:
    /// previews downloaded before the small sizes existed get them here, without asking the server again.
    func getImage(ocId: String, etag: String, ext: String, userId: String, urlBase: String) -> UIImage? {
        let fileNamePath = self.utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId, etag: etag, ext: ext, userId: userId, urlBase: urlBase)

        if let image = UIImage(contentsOfFile: fileNamePath) {
            return image
        }

        guard let small = global.previewSmallSizes.first(where: { $0.ext == ext }),
              let image256 = UIImage(contentsOfFile: self.utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId, etag: etag, ext: global.previewExt256, userId: userId, urlBase: urlBase)) else {
            return nil
        }

        return createImageSmall(image: image256, shortSide: small.shortSide, fileNamePath: fileNamePath)
    }

    /// Returns the smallest stored preview (64 px), for a cell to show at once while the one of its size loads.
    ///
    /// Meant for the main thread: it only reads a file of a few KB and never makes one, so a cell
    /// has a picture in the same pass that configures it instead of staying empty until a task answers.
    func getImagePlaceholder(ocId: String, etag: String, userId: String, urlBase: String) -> UIImage? {
        UIImage(contentsOfFile: self.utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId, etag: etag, ext: global.previewExt64, userId: userId, urlBase: urlBase))
    }

    /// Makes the 64 px preview from the 256 px one when it is missing, so `getImagePlaceholder` finds it
    /// the next time. Previews downloaded before the small sizes existed do not have it. Call it off the main thread.
    func createImagePlaceholderIfNeeded(ocId: String, etag: String, userId: String, urlBase: String) {
        guard !utilityFileSystem.fileProviderStorageImageExists(ocId, etag: etag, ext: global.previewExt64, userId: userId, urlBase: urlBase) else {
            return
        }
        _ = getImage(ocId: ocId, etag: etag, ext: global.previewExt64, userId: userId, urlBase: urlBase)
    }

    func existsImage(ocId: String, etag: String, ext: String, userId: String, urlBase: String) -> Bool {
        return FileManager().fileExists(atPath: self.utilityFileSystem.getDirectoryProviderStorageImageOcId(ocId, etag: etag, ext: ext, userId: userId, urlBase: urlBase))
    }

    func imageFromVideo(url: URL, at time: TimeInterval, completion: @escaping (UIImage?) -> Void) {
        DispatchQueue.global(qos: .userInteractive).async {
            let asset = AVURLAsset(url: url)
            let assetIG = AVAssetImageGenerator(asset: asset)

            assetIG.appliesPreferredTrackTransform = true
            assetIG.apertureMode = AVAssetImageGenerator.ApertureMode.encodedPixels

            let cmTime = CMTime(seconds: time, preferredTimescale: 60)
            let thumbnailImageRef: CGImage
            do {
                thumbnailImageRef = try assetIG.copyCGImage(at: cmTime, actualTime: nil)
            } catch let error {
                print("Error: \(error)")
                return completion(nil)
            }

            DispatchQueue.main.async {
                completion(UIImage(cgImage: thumbnailImageRef))
            }
        }
    }

    func pdfThumbnail(url: URL, width: CGFloat = 240, scale: CGFloat) -> UIImage? {
        guard let data = try? Data(contentsOf: url), let page = PDFDocument(data: data)?.page(at: 0) else {
            return nil
        }
        let pageSize = page.bounds(for: .mediaBox)
        guard pageSize.width > 0 else { return nil }
        let pdfScale = width / pageSize.width * max(scale, 1)
        let thumbnailSize = CGSize(width: pageSize.width * pdfScale, height: pageSize.height * pdfScale)

        return page.thumbnail(of: thumbnailSize, for: .mediaBox)
    }

    func createAvatar(displayName: String, size: CGFloat) -> UIImage? {
        func usernameToColor(_ username: String) -> CGColor {
            // Normalize hash
            let lowerUsername = username.lowercased()
            var hash: String
            // swiftlint:disable force_try
            let regex = try! NSRegularExpression(pattern: "^([0-9a-f]{4}-?){8}$")
            // swiftlint:enable force_try
            let matches = regex.matches(
                in: username,
                range: NSRange(username.startIndex..., in: username))

            if !matches.isEmpty {
                // Already a md5 hash?
                // done, use as is.
                hash = lowerUsername
            } else {
                hash = lowerUsername.md5()
            }

            hash = hash.replacingOccurrences(of: "[^0-9a-f]", with: "", options: .regularExpression)

            // userColors has 18 colors by default
            let result = hash.compactMap(\.hexDigitValue)
            let userColorIx = result.reduce(0, { $0 + $1 }) % 18

            return NCBrandColor.shared.userColors[userColorIx]
        }

        guard let initials = displayName.uppercaseInitials else {
            return nil
        }
        let userColor = usernameToColor(displayName)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        var avatarImage: UIImage?

        UIGraphicsBeginImageContextWithOptions(rect.size, false, 3.0)
        let context = UIGraphicsGetCurrentContext()
        UIBezierPath(roundedRect: rect, cornerRadius: rect.size.height).addClip()
        context?.setFillColor(userColor)
        context?.fill(rect)
        let textStyle = NSMutableParagraphStyle()
        textStyle.alignment = NSTextAlignment.center
        let lineHeight = UIFont.systemFont(ofSize: UIFont.systemFontSize).pointSize
        NSString(string: initials)
            .draw(
                in: CGRect(x: 0, y: (size - lineHeight) / 2, width: size, height: lineHeight),
                withAttributes: [NSAttributedString.Key.paragraphStyle: textStyle])
        avatarImage = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()

        return avatarImage
    }

#if !EXTENSION
    func convertSVGtoPNGWriteToUserData(serverUrl: String,
                                        size: CGFloat = 256,
                                        rewrite: Bool,
                                        trimTransparentPixels: Bool = true,
                                        account: String,
                                        id: Int? = nil) async -> (image: UIImage?, id: Int?) {
        var serverUrl = serverUrl
        if let url = serverUrl.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            serverUrl = URL(string: url)?.absoluteString ?? serverUrl
        }
        let fileNamePNG = utilityFileSystem.replaceExtension(fileName: URL(fileURLWithPath: serverUrl).lastPathComponent, with: "png")
        let pathPNG = utilityFileSystem.createServerUrl(serverUrl: utilityFileSystem.directoryUserData, fileName: fileNamePNG)

        if !FileManager.default.fileExists(atPath: pathPNG) || rewrite {
            let results = await NextcloudKit.shared.downloadContentAsync(serverUrl: serverUrl, account: account)

            guard results.error == .success,
                  let data = results.responseData?.data else {
                return(nil, id)
            }

            // is an image
            if let image = UIImage(data: data) {
                let ratio = image.size.height / image.size.width
                let size = CGSize(width: size, height: size * ratio)
                let renderFormat = UIGraphicsImageRendererFormat.default()
                renderFormat.opaque = false
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: size.width, height: size.height), format: renderFormat)
                let newImage = renderer.image { _ in
                    image.draw(in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                }
                guard let pngImageData = newImage.pngData() else {
                    return(nil, id)
                }

                do {
                    try pngImageData.write(to: URL(fileURLWithPath: pathPNG))
                    return(newImage, id)
                } catch {
                    return(nil, id)
                }
            }

            // is a SVG
            do {
                let image = try await NCSVGRenderer().renderSVGToUIImage(svgData: data, size: CGSize(width: size, height: size), trimTransparentPixels: trimTransparentPixels)
                guard let image,
                      let pngImageData = image.pngData() else {
                        return(nil, id)
                }
                try pngImageData.write(to: URL(fileURLWithPath: pathPNG))
                return(image, id)
            } catch {
                return(nil, id)
            }
        } else {
            do {
                let data = try Data(contentsOf: URL(fileURLWithPath: pathPNG))
                return(UIImage(data: data), id)
            } catch {
                return(nil, id)
            }
        }
    }
#endif

    func getUserStatus(userIcon: String?, userStatus: String?, userMessage: String?) -> (statusImage: UIImage?, statusImageColor: UIColor, statusMessage: String, descriptionMessage: String) {
        var statusImage: UIImage?
        var statusImageColor: UIColor = .black
        var statusMessage: String = ""
        var descriptionMessage: String = ""
        var messageUserDefined: String = ""

        if userStatus?.lowercased() == "online" {
            statusImage = UIImage(systemName: "checkmark.circle.fill")?.withTintColor(.systemGreen).withRenderingMode(.alwaysOriginal)
            statusImageColor = UIColor.systemGreen
            messageUserDefined = NSLocalizedString("_online_", comment: "")
        }
        if userStatus?.lowercased() == "away" {
            statusImage = UIImage(systemName: "clock.fill")?.withTintColor(.systemYellow).withRenderingMode(.alwaysOriginal)
            statusImageColor = UIColor.systemYellow
            messageUserDefined = NSLocalizedString("_away_", comment: "")
        }
        if userStatus?.lowercased() == "dnd" {
            statusImage = UIImage(systemName: "minus.circle.fill")?.withTintColor(.systemRed).withRenderingMode(.alwaysOriginal)
            statusImageColor = UIColor.systemRed
            messageUserDefined = NSLocalizedString("_dnd_", comment: "")
            descriptionMessage = NSLocalizedString("_dnd_description_", comment: "")
        }
        if userStatus?.lowercased() == "offline" || userStatus?.lowercased() == "invisible" {
            statusImage = UIImage(systemName: "circle")?.withTintColor(.init(named: "SystemBackgroundInverted")!).withRenderingMode(.alwaysOriginal)
            statusImageColor = .init(named: "SystemBackgroundInverted")!
            messageUserDefined = NSLocalizedString("_invisible_", comment: "")
            descriptionMessage = NSLocalizedString("_invisible_description_", comment: "")
        }
        if userStatus?.lowercased() == "busy" {
            statusImage = UIImage(systemName: "circle.fill")?.withTintColor(.systemRed).withRenderingMode(.alwaysOriginal)
            statusImageColor = UIColor.systemRed
            messageUserDefined = NSLocalizedString("_busy_", comment: "")
        }

        if let userIcon = userIcon {
            statusMessage = userIcon + " "
        }
        if let userMessage = userMessage {
            statusMessage += userMessage
        }

        statusMessage = statusMessage.trimmingCharacters(in: .whitespaces)

        if statusMessage.isEmpty {
            statusMessage = messageUserDefined
        }

        return(statusImage, statusImageColor, statusMessage, descriptionMessage)
    }

    func memorySizeOfImage(_ image: UIImage) -> Int {
        guard let imageData = image.pngData() else { return 0 }
        return imageData.count
    }
}
