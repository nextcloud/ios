// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit
import NextcloudKit
import Alamofire
import LucidBanner

extension NCCollectionViewCommon: UICollectionViewDelegate {
    @MainActor
    func didSelectMetadata(_ metadata: tableMetadata, withOcIds: Bool, viewerTransitionSource: NCMediaViewerTransitionSource?) async {
        let capabilities = await NKCapabilities.shared.getCapabilities(for: session.account)

        if metadata.e2eEncrypted {
            if capabilities.e2EEEnabled {
                if !NCPreferences().isEndToEndEnabled(account: metadata.account) {
                    do {
                        let e2ee = NCEndToEndSetup(controller: controller)
                        try await e2ee.start()
                    } catch let error as NKError {
                        if error.errorCode == NSUserCancelledError {
                            return
                        }
                        await showErrorBanner(windowScene: windowScene, error: error)
                        return
                    } catch {
                        await showErrorBanner(windowScene: windowScene, error: NKError(error: error))
                        return
                    }
                }
            } else {
                await showInfoBanner(windowScene: windowScene, text: "_e2e_server_disabled_")
                return
            }
        }

        func downloadFile() async {
            var downloadRequest: DownloadRequest?
            var banner: LucidBanner?
            var token: Int?

            (banner, token) = showHudBanner(windowScene: windowScene,
                                            title: "_download_in_progress_",
                                            stage: .button,
                                            onButtonTap: {
                if let request = downloadRequest {
                    request.cancel()
                }
            })

            guard let  metadata = await database.setMetadataSessionInWaitDownloadAsync(ocId: metadata.ocId,
                                                                                       session: self.networking.sessionDownload,
                                                                                       selector: global.selectorLoadFileView,
                                                                                       sceneIdentifier: self.controller?.sceneIdentifier) else {
                // The HUD has no auto-dismiss: close it, or it stays on screen.
                if let banner {
                    await banner.dismissAsync(for: token)
                }
                return
            }

            let results = await self.networking.downloadFile(metadata: metadata) { request in
                downloadRequest = request
            } progressHandler: { progress in
                Task {@MainActor in
                    banner?.update(
                        payload: LucidBannerPayload.Update(progress: Double(progress.fractionCompleted)),
                        for: token)
                }
            }

            if let banner {
                await banner.dismissAsync(for: token)
            }

            if results.nkError == .success || results.nkError == .cancelled {
                print("ok")
            } else {
                await showErrorBanner(windowScene: windowScene, error: results.nkError, context: .download(fileName: metadata.fileNameView))
            }
        }

        if metadata.directory {
            await pushMetadata(metadata)
        } else {
            let image = utility.getImage(ocId: metadata.ocId, etag: metadata.etag, ext: self.global.previewExt1024, userId: metadata.userId, urlBase: metadata.urlBase)
            let fileExists = utilityFileSystem.fileProviderStorageExists(metadata)

            // --- E2EE -------
            if metadata.isDirectoryE2EE {
                if fileExists {
                    if let vc = await NCViewer().getViewerController(metadata: metadata, delegate: self, viewerTransitionSource: viewerTransitionSource) {
                        self.navigationController?.pushViewController(vc, animated: true)
                    }
                } else {
                    await downloadFile()
                }
                return
            }
            // ---------------

            if metadata.isImage || metadata.isAudioOrVideo {
                let metadatas = self.dataSource.getMetadatas()
                let ocIds = metadatas.filter { $0.classFile == NKTypeClassFile.image.rawValue ||
                    $0.classFile == NKTypeClassFile.video.rawValue ||
                    $0.classFile == NKTypeClassFile.audio.rawValue }.map(\.ocId)

                if let vc = await NCViewer().getViewerController(metadata: metadata, ocIds: withOcIds ? ocIds : nil, image: image, delegate: self, viewerTransitionSource: viewerTransitionSource) {
                    self.navigationController?.pushViewController(vc, animated: true)
                }
            } else if !metadata.isDirectoryE2EE, metadata.isDocumentEditorAvailable || utilityFileSystem.fileProviderStorageExists(metadata) || metadata.name == self.global.talkName {
                if let vc = await NCViewer().getViewerController(metadata: metadata, image: image, delegate: self, viewerTransitionSource: viewerTransitionSource) {
                    self.navigationController?.pushViewController(vc, animated: true)
                }
            } else if NextcloudKit.shared.isNetworkReachable() {
                guard let  metadata = await database.setMetadataSessionInWaitDownloadAsync(ocId: metadata.ocId,
                                                                                           session: self.networking.sessionDownload,
                                                                                           selector: global.selectorLoadFileView,
                                                                                           sceneIdentifier: self.controller?.sceneIdentifier) else {
                    return
                }

                if metadata.name == "files" {
                    await downloadFile()
                } else if !metadata.url.isEmpty,
                          let vc = await NCViewer().getViewerController(metadata: metadata, delegate: self, viewerTransitionSource: viewerTransitionSource) {
                    self.navigationController?.pushViewController(vc, animated: true)
                }
            } else {
                await showErrorBanner(windowScene: windowScene,
                                      title: NCErrorContext.openDocument(fileName: metadata.fileNameView).failureTitle ?? "_error_",
                                      text: "_go_online_",
                                      errorCode: NCGlobal.shared.errorOfflineNotAllowed)
            }
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let metadata = self.dataSource.getMetadata(indexPath: indexPath) else {
            return
        }
        var viewerTransitionSource: NCMediaViewerTransitionSource?

        if self.isEditMode {
            // The data source can be newer than what the collection view shows, because the view
            // is reloaded a moment later. Then the touched cell may belong to another file, and
            // `reloadItems` would crash on the different number of items: reload and ignore the touch.
            guard collectionView.numberOfSections == self.dataSource.numberOfSections(),
                  collectionView.numberOfItems(inSection: indexPath.section) == self.dataSource.numberOfItemsInSection(indexPath.section) else {
                collectionView.reloadData()
                return
            }
            if let index = self.fileSelect.firstIndex(of: metadata.ocId) {
                self.fileSelect.remove(at: index)
            } else {
                self.fileSelect.append(metadata.ocId)
            }
            self.collectionView.reloadItems(at: [indexPath])
            self.tabBarSelect?.update(fileSelect: self.fileSelect, metadatas: self.getSelectedMetadatas(), userId: metadata.userId)
            self.collectionView.collectionViewLayout.invalidateLayout()
            return
        }

        if let cell = collectionView.cellForItem(at: indexPath) as? NCCellMainProtocol {
            viewerTransitionSource = cell.viewerTransitionSource()
        }

        Task {
            await didSelectMetadata(metadata, withOcIds: true, viewerTransitionSource: viewerTransitionSource)
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard let metadata = self.dataSource.getMetadata(indexPath: indexPath),
              metadata.classFile != NKTypeClassFile.url.rawValue,
              !isEditMode
        else {
            return nil
        }
        let identifier = indexPath as NSCopying
        var image = utility.getImage(ocId: metadata.ocId, etag: metadata.etag, ext: global.previewExt1024, userId: metadata.userId, urlBase: metadata.urlBase)
        let cell = collectionView.cellForItem(at: indexPath)

        if image == nil {
            if cell is NCListCell {
                image = (cell as? NCListCell)?.imageItem.image
            } else if cell is NCGridCell {
                image = (cell as? NCGridCell)?.imageItem.image
            } else if cell is NCPhotoCell {
                image = (cell as? NCPhotoCell)?.imageItem.image
            }
        }

        return UIContextMenuConfiguration(identifier: identifier, previewProvider: {
            return nil
        }, actionProvider: { _ in
            let contextMenu = NCContextMenuMain(metadata: metadata.detachedCopy(), viewController: self, controller: self.controller, sender: cell)
            return contextMenu.viewMenu()
        })
    }

    // Report long-press menus to the monitor, so reloads wait until the menu is closed.
    func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        NCMenuPresentationMonitor.shared.menuWillShow(collectionView)
    }

    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionAnimating?) {
        if let animator {
            animator.addCompletion {
                NCMenuPresentationMonitor.shared.menuDidHide(collectionView)
            }
        } else {
            NCMenuPresentationMonitor.shared.menuDidHide(collectionView)
        }
    }

    func collectionView(_ collectionView: UICollectionView, willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration, animator: UIContextMenuInteractionCommitAnimating) {
        animator.addCompletion {
            if let indexPath = configuration.identifier as? IndexPath {
                self.collectionView(collectionView, didSelectItemAt: indexPath)
            }
        }
    }
}
