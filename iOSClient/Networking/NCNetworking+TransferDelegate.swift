// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import Photos

extension NCNetworking: NCTransferDelegate {
    func setupTransferDelegate() {
        Task {
            await NCNetworking.shared.transferDispatcher.addDelegate(self)
        }
    }

    func transferReloadData(serverUrl: String?) { }

    func transferReloadDataSource(serverUrl: String?, requestData: Bool, status: Int?) { }

    func transferProgressDidUpdate(progress: Float, totalBytes: Int64, totalBytesExpected: Int64, fileName: String, serverUrl: String) { }

    func transferChange(networkingStatus: String,
                        account: String,
                        fileName: String,
                        serverUrl: String,
                        selector: String?,
                        ocId: String,
                        destination: String?,
                        error: NKError) {
        Task { @MainActor in
            // DOWNLOADED
            guard error == .success,
                  networkingStatus == self.global.networkingStatusDownloaded,
                  let metadata = await NCManageDatabase.shared.getMetadataFromOcIdAsync(ocId)
            else {
                return
            }
            let selector = selector ?? metadata.sessionSelector
            /// Select UIWindowScene active in serverUrl
            var controller: NCMainTabBarController?
            let windowScenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            if windowScenes.count == 1 {
                controller = SceneManager.shared.getController(window: UIApplication.shared.mainAppWindow)
            } else if let sceneIdentifier = metadata.sceneIdentifier,
                      let tabBarController = SceneManager.shared.getController(sceneIdentifier: sceneIdentifier) {
                controller = tabBarController
            } else {
                for windowScene in windowScenes {
                    if let rootViewController = SceneManager.shared.getController(window: windowScene.keyWindow),
                       rootViewController.currentServerUrl() == metadata.serverUrl {
                        controller = rootViewController
                        break
                    }
                }
            }
            guard let controller else { return }
            let windowScene = SceneManager.shared.getWindowScene(controller: controller)

            switch selector {
            case NCGlobal.shared.selectorLoadFileQuickLook:
                guard metadata.isModifiableWithQuickLook else { return }

                let fileNamePath = self.utilityFileSystem.getDirectoryProviderStorageOcId(metadata.ocId,
                                                                                          fileName: metadata.fileNameView,
                                                                                          userId: metadata.userId,
                                                                                          urlBase: metadata.urlBase)
                if metadata.isPDF {
                    // Quick Look reads the ordinary provider cache. Restore a pinned save
                    // first if a download or a cache eviction replaced the working file.
                    do {
                        if let store = NCPDFEditStore(metadata), let edit = try store.current(metadata.ocId) {
                            try store.install(edit)
                        }
                    } catch {
                        await showErrorBanner(windowScene: windowScene, error: NKError(error: error))
                        return
                    }
                    let viewer = NCViewerQuickLook(with: URL(fileURLWithPath: fileNamePath), isEditingEnabled: true, metadata: metadata)
                    controller.present(viewer, animated: true)
                    return
                }
                // One stable copy per photo, so repeated edits overwrite it instead of piling up.
                let directoryTemp = NSTemporaryDirectory() + "QuickLookEdit/" + metadata.ocId
                try? FileManager.default.createDirectory(atPath: directoryTemp, withIntermediateDirectories: true)
                let fileNameTemp = directoryTemp + "/" + metadata.fileNameView
                let viewerQuickLook = NCViewerQuickLook(with: URL(fileURLWithPath: fileNameTemp), isEditingEnabled: true, metadata: metadata)
                if let image = UIImage(contentsOfFile: fileNamePath) {
                    if let data = image.jpegData(compressionQuality: 1) {
                        do {
                            try data.write(to: URL(fileURLWithPath: fileNameTemp))
                        } catch {
                            return
                        }
                    }
                    let navigationController = UINavigationController(rootViewController: viewerQuickLook)
                    navigationController.modalPresentationStyle = .fullScreen
                    controller.present(navigationController, animated: true)
                } else {
                    self.utilityFileSystem.copyFile(atPath: fileNamePath, toPath: fileNameTemp)
                    controller.present(viewerQuickLook, animated: true)
                }

            case NCGlobal.shared.selectorLoadFileView:
                guard !isAppInBackground
                else {
                    return
                }

                if metadata.contentType.contains("opendocument") && !metadata.isDocumentEditorAvailable {
                    await NCCreate().createActivityViewController(selectedMetadata: [metadata], controller: controller, presentViewController: controller, sender: nil)
                } else if metadata.classFile == NKTypeClassFile.compress.rawValue || metadata.classFile == NKTypeClassFile.unknow.rawValue {
                    await NCCreate().createActivityViewController(selectedMetadata: [metadata], controller: controller, presentViewController: controller, sender: nil)
                } else {
                    if let viewController = controller.currentViewController() {
                        let image = NCUtility().getImage(ocId: metadata.ocId, etag: metadata.etag, ext: NCGlobal.shared.previewExt1024, userId: metadata.userId, urlBase: metadata.urlBase)
                        Task {
                            if let vc = await NCViewer().getViewerController(metadata: metadata, image: image, delegate: viewController, viewerTransitionSource: nil) {
                                viewController.navigationController?.pushViewController(vc, animated: true)
                            }
                        }
                    }
                }

            case NCGlobal.shared.selectorOpenIn:
                guard !isAppInBackground
                else {
                    return
                }

                await NCCreate().createActivityViewController(selectedMetadata: [metadata], controller: controller, presentViewController: controller, sender: nil)

            case NCGlobal.shared.selectorSaveAlbum:

                let fileNamePath = utilityFileSystem.getDirectoryProviderStorageOcId(
                    metadata.ocId,
                    fileName: metadata.fileNameView,
                    userId: metadata.userId,
                    urlBase: metadata.urlBase)

                NCAskAuthorization().askAuthorizationPhotoLibrary(controller: controller) { hasPermission in
                    guard hasPermission else {
                        Task {@MainActor in
                            await showErrorBanner(windowScene: windowScene,
                                                  text: "_access_photo_not_enabled_msg_",
                                                  errorCode: NCGlobal.shared.errorInternalError)
                        }
                        return
                    }

                    do {
                        if metadata.isImage {
                            let data = try Data(contentsOf: URL(fileURLWithPath: fileNamePath))
                            PHPhotoLibrary.shared().performChanges({
                                let assetRequest = PHAssetCreationRequest.forAsset()
                                assetRequest.addResource(with: .photo, data: data, options: nil)
                            }) { success, _ in
                                if !success {
                                    Task {
                                        await showErrorBanner(windowScene: windowScene,
                                                              text: "_file_not_saved_cameraroll_",
                                                              errorCode: NCGlobal.shared.errorInternalError)
                                    }
                                }
                            }
                        } else if metadata.isVideo {
                            PHPhotoLibrary.shared().performChanges({
                                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: URL(fileURLWithPath: fileNamePath))
                            }) { success, _ in
                                if !success {
                                    Task {
                                        await showErrorBanner(windowScene: windowScene,
                                                              text: "_file_not_saved_cameraroll_",
                                                              errorCode: NCGlobal.shared.errorInternalError)
                                    }
                                }
                            }
                        } else {
                            Task {
                                await showErrorBanner(windowScene: windowScene,
                                                      text: "_file_not_saved_cameraroll_",
                                                      errorCode: NCGlobal.shared.errorInternalError)
                            }
                            return
                        }
                    } catch {
                        Task {
                            await showErrorBanner(windowScene: windowScene,
                                                  text: "_file_not_saved_cameraroll_",
                                                  errorCode: NCGlobal.shared.errorInternalError)
                        }
                    }
                }

            case NCGlobal.shared.selectorSaveAsScan:

                let fileNamePath = utilityFileSystem.getDirectoryProviderStorageOcId(
                    metadata.ocId,
                    fileName: metadata.fileNameView,
                    userId: metadata.userId,
                    urlBase: metadata.urlBase
                )
                let fileNameDestination = utilityFileSystem.createFileName("scan.png", fileDate: Date(), fileType: PHAssetMediaType.image, notUseMask: true)
                let fileNamePathDestination = utilityFileSystem.createServerUrl(serverUrl: utilityFileSystem.directoryScan, fileName: fileNameDestination)

                utilityFileSystem.copyFile(atPath: fileNamePath, toPath: fileNamePathDestination)

                if let navigationController = UIStoryboard(name: "NCScan", bundle: nil).instantiateInitialViewController() {
                    navigationController.modalPresentationStyle = UIModalPresentationStyle.pageSheet
                    let viewController = navigationController.presentedViewController as? NCScan
                    viewController?.serverUrl = controller.currentServerUrl()
                    viewController?.controller = controller
                    controller.present(navigationController, animated: true, completion: nil)
                }

            case NCGlobal.shared.selectorOpenDetail:
                NotificationCenter.default.postOnMainThread(name: NCGlobal.shared.notificationCenterOpenMediaDetail, userInfo: ["ocId": metadata.ocId])

            default:
               break
            }
        }
    }

    @MainActor
    func viewerFile(account: String, fileId: String, viewController: UIViewController) async {
        let windowScene = SceneManager.shared.getWindowScene(controller: viewController.tabBarController)
        if let metadata = await NCManageDatabase.shared.getMetadataFromFileIdAsync(fileId, account: account) {
            do {
                let attr = try FileManager.default.attributesOfItem(atPath: utilityFileSystem.getDirectoryProviderStorageOcId(
                    metadata.ocId,
                    fileName: metadata.fileNameView,
                    userId: metadata.userId,
                    urlBase: metadata.urlBase)
                )
                let fileSize = attr[FileAttributeKey.size] as? UInt64 ?? 0
                if fileSize > 0 {
                    if let vc = await NCViewer().getViewerController(metadata: metadata, delegate: viewController, viewerTransitionSource: nil) {
                        viewController.navigationController?.pushViewController(vc, animated: true)
                    }
                    return
                }
            } catch {
                print("Error: \(error)")
            }
        }

        let resultsFile = await NextcloudKit.shared.getFileFromFileIdAsync(fileId: fileId, account: account)

        guard resultsFile.error == .success, let file = resultsFile.file else {
            let error = resultsFile.error == .success ? NKError(errorCode: NCGlobal.shared.errorResourceNotFound, errorDescription: "File not found") : resultsFile.error

            Task {
                await showErrorBanner(windowScene: windowScene,
                                      error: error)
            }
            return
        }

        let metadata = await NCManageDatabaseCreateMetadata().convertFileToMetadataAsync(file)
        await NCManageDatabase.shared.addMetadataAsync(metadata)

        let fileNameLocalPath = self.utilityFileSystem.getDirectoryProviderStorageOcId(
            metadata.ocId,
            fileName: metadata.fileNameView,
            userId: metadata.userId,
            urlBase: metadata.urlBase
        )

        if metadata.isAudioOrVideo {
            if let vc = await NCViewer().getViewerController(metadata: metadata, delegate: viewController, viewerTransitionSource: nil) {
                viewController.navigationController?.pushViewController(vc, animated: true)
            }
            return
        }

        let results = await NextcloudKit.shared.downloadAsync(
            serverUrlFileName: metadata.serverUrlFileName,
            fileNameLocalPath: fileNameLocalPath,
            account: account) { _ in
        } taskHandler: { task in
            Task {
                let ocId = metadata.ocId
                await NCManageDatabase.shared.setMetadataSessionAsync(ocId: ocId,
                                                                      sessionTaskIdentifier: task.taskIdentifier,
                                                                      status: self.global.metadataStatusDownloading)
            }
        } progressHandler: { _ in

        }

        let allHeaderFields = results.response?.response?.allHeaderFields
        let etag = nkComm.findHeader("oc-etag", allHeaderFields: allHeaderFields)

        await NCManageDatabase.shared.setMetadataSessionAsync(ocId: metadata.ocId,
                                                              session: "",
                                                              sessionTaskIdentifier: 0,
                                                              sessionError: "",
                                                              status: self.global.metadataStatusNormal,
                                                              etag: etag)

        if results.nkError == .success {
            await NCManageDatabase.shared.addLocalFilesAsync(metadatas: [metadata])
            if let vc = await NCViewer().getViewerController(metadata: metadata, delegate: viewController, viewerTransitionSource: nil) {
                viewController.navigationController?.pushViewController(vc, animated: true)
            }
        }
    }

    // MARK: -

    @MainActor
    func openFileView(serverUrl: String,
                      metadata: tableMetadata? = nil,
                      sceneIdentifier: String) async {
        guard let controller = SceneManager.shared.getController(sceneIdentifier: sceneIdentifier) else { return }
        controller.openSidebarFiles()
        guard let navigationController = controller.viewControllers?.first as? UINavigationController
        else { return }
        controller.selectedIndex = 0

        if let viewController = navigationController.topViewController as? NCFiles {
            await viewController.open(metadata: metadata)
        }
    }

    @MainActor
    func moveInFolder(serverUrl: String, sceneIdentifier: String) async -> NCFiles? {
        guard let controller = SceneManager.shared.getController(sceneIdentifier: sceneIdentifier) else { return nil }
        controller.openSidebarFiles()
        guard let navigationController = controller.viewControllers?.first as? UINavigationController
        else {
            return nil
        }

        let session = NCSession.shared.getSession(controller: controller)
        var serverUrlPush = utilityFileSystem.getHomeServer(session: session)

        navigationController.popToRootViewController(animated: false)
        controller.selectedIndex = 0

        if serverUrlPush == serverUrl,
           let files = navigationController.topViewController as? NCFiles {
            return files
        }

        guard serverUrl.hasPrefix(serverUrlPush) else {
            return nil
        }

        let diffDirectory = String(serverUrl.dropFirst(serverUrlPush.count))
        var subDirs = diffDirectory.split(separator: "/")

        var lastFilesViewController: NCFiles?

        while serverUrlPush != serverUrl, !subDirs.isEmpty {
            let dir = String(subDirs.removeFirst())

            serverUrlPush = utilityFileSystem.createServerUrl(
                serverUrl: serverUrlPush,
                fileName: dir
            )

            if let viewController = controller.navigationCollectionViewCommon.first(where: {
                $0.navigationController == navigationController &&
                $0.serverUrl == serverUrlPush
            })?.viewController as? NCFiles {

                navigationController.pushViewController(viewController, animated: false)
                lastFilesViewController = viewController

            } else if let viewController = UIStoryboard(name: "NCFiles", bundle: nil).instantiateInitialViewController() as? NCFiles {

                viewController.serverUrl = serverUrlPush
                viewController.titleCurrentFolder = dir
                viewController.navigationItem.backButtonTitle = dir

                controller.navigationCollectionViewCommon.append(
                    NavigationCollectionViewCommon(
                        serverUrl: serverUrlPush,
                        navigationController: navigationController,
                        viewController: viewController
                    )
                )

                navigationController.pushViewController(viewController, animated: false)
                lastFilesViewController = viewController

            } else {
                return nil
            }
        }

        return serverUrlPush == serverUrl ? lastFilesViewController : nil
    }
}
