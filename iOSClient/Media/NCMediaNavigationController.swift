// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import NextcloudKit
import SwiftUI

class NCMediaNavigationController: NCMainNavigationController {
    static let photosAddedToAlbumNotification = Notification.Name("NCMediaPhotosAddedToAlbumNotification")

    // MARK: - Right

    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(handlePhotosAddedToAlbumNotification(_:)), name: Self.photosAddedToAlbumNotification, object: nil)
    }

    override func updateLeadingItems() {
        guard let media = topViewController as? NCMedia else {
            super.updateLeadingItems()
            return
        }
        super.updateLeadingItems()

        // Rebuild from Media's state, not UIKit's derived leftBarButtonItems.
        // Moving items into groups can change that getter during Select/Cancel.
        var items: [UIBarButtonItem] = [media.buttonDateBarItem, media.buttonPlacesBarItem]
        if !NCBrandOptions.shared.disable_map_services {
            items.append(media.buttonMapBarItem)
        }
        // The sidebar column, when shown, replaces this button.
        if media === viewControllers.first, let controller, !controller.showsSidebarRail, !media.isEditMode {
            items.insert(sidebarButtonItem, at: 0)
        }
        if media.searchActivityIndicator.isAnimating {
            items.append(media.searchActivityBarButtonItem)
        }
        media.navigationItem.leadingItemGroups = items.map { item in
            UIBarButtonItemGroup(barButtonItems: [item], representativeItem: nil)
        }
    }

    override func setNavigationRightItems() async {
        guard let media = topViewController as? NCMedia else {
            return
        }

        if media.isEditMode {
            media.tabBarSelect.show()
        } else {
            media.tabBarSelect.hide()
        }
        let menu = await createOptionMenu()
        guard topViewController === media else { return }
        setOptionMenu(menu, for: media.navigationItem)
        showFilterButton(for: media)
        configureSidebarButton()
    }

    /// The filters have their own button, next to the options menu: the icon is filled
    /// while a filter is on, so a filtered timeline is recognizable at a glance.
    private lazy var filterBarButtonItem: UIBarButtonItem = {
        let item = UIBarButtonItem(image: UIImage(systemName: "line.3.horizontal.decrease.circle"), menu: filterMenu())
        item.accessibilityLabel = NSLocalizedString("_filter_", comment: "")
        return item
    }()

    override func updateNavigationMenu() async {
        // The map and the place screens pushed from Media set their own bar items.
        guard let media = topViewController as? NCMedia else { return }
        await super.updateNavigationMenu()
        // The base class clears the trailing items after installing the options menu.
        guard topViewController === media else { return }
        showFilterButton(for: media)
    }

    private func showFilterButton(for media: NCMedia) {
        updateFilterButton(for: media)
        media.navigationItem.trailingItemGroups = media.isEditMode ? [] : [
            UIBarButtonItemGroup(barButtonItems: [filterBarButtonItem], representativeItem: nil)
        ]
    }

    private func updateFilterButton(for media: NCMedia) {
        let image = media.filter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
        filterBarButtonItem.image = UIImage(systemName: image)
    }

    /// Sort, filter and the other views of the Media timeline in one menu, laid out as in the Photos app:
    /// the two sort orders side by side, then the filters with a check on the active one, then the views
    /// that open their own screen. Rebuilt each time it opens.
    private func filterMenu() -> UIMenu {
        UIMenu(title: "", children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self, let media = self.topViewController as? NCMedia else {
                completion([])
                return
            }
            var sections: [UIMenuElement] = []

            // A server that cannot sort by the date taken has only one order: no choice to show.
            if media.supportsCaptureDateSort {
                let modified = UIAction(title: NSLocalizedString("_media_date_modified_", comment: ""),
                                        image: self.utility.loadImage(named: "clock"),
                                        state: media.dateSort == .modified ? .on : .off) { _ in
                    Task { await media.setDateSort(.modified) }
                }
                let captured = UIAction(title: NSLocalizedString("_media_date_captured_", comment: ""),
                                        image: self.utility.loadImage(named: "camera"),
                                        state: media.dateSort == .captured ? .on : .off) { _ in
                    Task { await media.setDateSort(.captured) }
                }
                sections.append(UIMenu(options: [.displayInline, .singleSelection], preferredElementSize: .medium, children: [modified, captured]))
            }

            func filterAction(_ filter: NCMediaFilter, title: String, image: String) -> UIAction {
                UIAction(title: NSLocalizedString(title, comment: ""), image: self.utility.loadImage(named: image), state: media.filter == filter ? .on : .off) { [weak self] _ in
                    // Tapping the active filter again clears it, also inside Media types.
                    let selected: NCMediaFilter = media.filter == filter ? .all : filter
                    guard media.filter != selected else { return }
                    media.filter = selected
                    self?.updateFilterButton(for: media)
                    Task { @MainActor in
                        await media.networkRemoveAll()
                        await media.loadDataSource()
                        media.searchNewMedia()
                    }
                }
            }
            // Same icon as the web Photos app. Before iOS 27, keep it apart from the date picker's "calendar".
            let onThisDayImage = if #available(iOS 27, *) { "calendar.day" } else { "calendar.badge.clock" }
            let mediaTypes = UIMenu(title: NSLocalizedString("_media_types_", comment: ""),
                                    image: self.utility.loadImage(named: "photo.on.rectangle"),
                                    options: .singleSelection,
                                    children: [
                                        filterAction(.photos, title: "_photos_", image: "photo"),
                                        filterAction(.videos, title: "_videos_", image: "video")
                                    ])
            sections.append(UIMenu(title: NSLocalizedString("_filter_", comment: ""), options: [.displayInline, .singleSelection], children: [
                filterAction(.all, title: "_all_items_", image: "square.grid.3x3"),
                filterAction(.favorites, title: "_favorites_", image: "star"),
                filterAction(.onThisDay, title: "_on_this_day_", image: onThisDayImage),
                mediaTypes
            ]))

            // These open their own screen, so they are not filters: a separate section.
            let folders = UIAction(title: NSLocalizedString("_folders_", comment: ""), image: self.utility.loadImage(named: "folder")) { [weak self] _ in
                self?.showFolder(path: "/", shared: false, title: NSLocalizedString("_folders_", comment: ""))
            }
            let sharedWithYou = UIAction(title: NSLocalizedString("_shared_with_you_", comment: ""), image: self.utility.loadImage(named: "shared.with.you")) { [weak self] _ in
                self?.showFolder(path: "/", shared: true, title: NSLocalizedString("_shared_with_you_", comment: ""))
            }
            let tags = UIAction(title: NSLocalizedString("_tags_", comment: ""), image: self.utility.loadImage(named: "tag")) { [weak self] _ in
                self?.showTags()
            }
            let labels = UIAction(title: NSLocalizedString("_media_labels_", comment: ""), image: self.utility.loadImage(named: "sparkle.magnifyingglass")) { [weak self] _ in
                self?.showLabels()
            }
            let duplicates = UIAction(title: NSLocalizedString("_media_duplicates_", comment: ""), image: self.utility.loadImage(named: "square.on.square")) { [weak self] _ in
                self?.showDuplicates()
            }
            // Both are found by analyzing the photos on the device, so one switch turns both off.
            let screens = NCBrandOptions.shared.disable_media_labels ? [folders, sharedWithYou, tags] : [folders, sharedWithYou, tags, labels, duplicates]
            sections.append(UIMenu(options: .displayInline, children: screens))
            completion(sections)
        }])
    }

    /// The tags on the user's images, as in Nextcloud Photos; a tag opens its photos, read-only.
    private func showTags() {
        guard let controller else { return }
        let account = controller.account
        let screen = TagsScreen(account: account) { [weak self, weak controller] tag in
            guard let self, let controller, controller.account == account else { return }
            self.pushViewController(self.hostingController(TagPhotosScreen(controller: controller, tag: tag), title: tag.name, account: account), animated: true)
        }
        pushViewController(hostingController(screen, title: NSLocalizedString("_tags_", comment: ""), account: account), animated: true)
    }

    /// The objects and scenes found on the device in the photos; a label opens its photos, read-only.
    private func showLabels() {
        guard let controller else { return }
        let account = controller.account
        let windowWidth: () -> CGFloat = { [weak controller] in controller?.view.window?.bounds.width ?? 0 }
        let dateSort = (topViewController as? NCMedia)?.dateSort ?? .modified
        let screen = MediaLabelsScreen(account: account, dateSort: dateSort, windowWidth: windowWidth) { [weak self, weak controller] title, photos in
            guard let self, let controller, controller.account == account else { return }
            let grid = PhotosGridView(controller: controller, photos: photos, albumTitle: title, onRemovePhoto: nil)
            self.pushViewController(self.hostingController(grid, title: title, account: account), animated: true)
        }
        pushViewController(hostingController(screen, title: NSLocalizedString("_media_labels_", comment: ""), account: account), animated: true)
    }

    /// The photos that look the same and were taken at the same moment; a picture opens
    /// its copies, where each can be deleted in the viewer.
    private func showDuplicates() {
        guard let controller else { return }
        let account = controller.account
        let windowWidth: () -> CGFloat = { [weak controller] in controller?.view.window?.bounds.width ?? 0 }
        let screen = MediaDuplicatesScreen(account: account, windowWidth: windowWidth) { [weak self, weak controller] title, photos in
            guard let self, let controller, controller.account == account else { return }
            let grid = PhotosGridView(controller: controller, photos: photos, albumTitle: title, onRemovePhoto: nil)
            self.pushViewController(self.hostingController(grid, title: title, account: account), animated: true)
        }
        pushViewController(hostingController(screen, title: NSLocalizedString("_media_duplicates_", comment: ""), account: account), animated: true)
    }

    /// A folder as the Folders view of Nextcloud Photos shows it, starting at the account's root;
    /// a subfolder opens the same screen one level down. `shared` shows what others shared instead.
    private func showFolder(path: String, shared: Bool, title: String) {
        guard let controller else { return }
        let account = controller.account
        let screen = PhotoFolderScreen(controller: controller, path: path, shared: shared, title: title) { [weak self, weak controller] folder in
            guard let self, let controller, controller.account == account else { return }
            self.showFolder(path: folder.path, shared: shared, title: folder.name)
        } onUseAsMediaFolder: { [weak self, weak controller] folder in
            guard let self, let controller, controller.account == account,
                  let media = self.viewControllers.first as? NCMedia else { return }
            Task {
                await media.setMediaPath(folder.path, account: account)
                self.popToRootViewController(animated: true)
            }
        }
        pushViewController(hostingController(screen, title: title, account: account), animated: true)
    }

    private func hostingController(_ view: some View, title: String, account: String) -> UIViewController {
        let hostingController = UIHostingController(rootView: view.environment(\.localAccount, account))
        hostingController.title = title
        hostingController.navigationItem.largeTitleDisplayMode = .never
        hostingController.view.tintColor = NCBrandColor.shared.getElement(account: account)
        return hostingController
    }

    override func createOptionMenu() async -> UIMenu? {
        guard let media = topViewController as? NCMedia else {
            return nil
        }
        let select = UIAction(title: NSLocalizedString("_select_", comment: ""),
                              image: utility.loadImage(named: "checkmark.circle")) { _ in
            media.setEditMode(true)
            Task {
                await self.updateMenuOption()
            }
        }

        let cancel = UIAction(title: NSLocalizedString("_cancel_", comment: ""),
                              image: utility.loadImage(named: "xmark", colors: [NCBrandColor.shared.iconImageColor], size: 24).withTintColor(NCBrandColor.shared.iconImageColor)) { _ in
            media.setEditMode(false)
            Task { @MainActor in
                await media.loadDataSource()
                await media.networkRemoveAll()
                // Searches stop while selecting: look again for new media.
                media.searchNewMedia()
            }
        }

        let viewLayoutMenu = UIMenu(title: "", options: .displayInline, children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else {
                    completion([])
                    return
                }

                let layoutForView = self.database.getLayoutForView(account: self.session.account, key: self.global.layoutViewMedia, serverUrl: "", layoutType: self.global.mediaLayoutRatio)
                var layout = layoutForView.layout

                // Overwrite default value
                if layout == self.global.layoutList {
                    layout = self.global.mediaLayoutRatio
                }

                let layoutTitle = (layout == self.global.mediaLayoutRatio) ? NSLocalizedString("_media_square_", comment: "") : NSLocalizedString("_media_ratio_", comment: "")
                let layoutImage = (layout == self.global.mediaLayoutRatio) ? self.utility.loadImage(named: "square.grid.3x3") : self.utility.loadImage(named: "rectangle.grid.3x2")

                let action = UIAction(title: layoutTitle, image: layoutImage) { _ in
                    Task {
                        if layout == self.global.mediaLayoutRatio {
                            self.database.setLayoutForView(account: self.session.account, key: self.global.layoutViewMedia, serverUrl: "", layout: self.global.mediaLayoutSquare)
                            media.layoutType = self.global.mediaLayoutSquare
                        } else {
                            self.database.setLayoutForView(account: self.session.account, key: self.global.layoutViewMedia, serverUrl: "", layout: self.global.mediaLayoutRatio)
                            media.layoutType = self.global.mediaLayoutRatio
                        }

                        media.collectionViewReloadData()
                    }
                }

                completion([action])
            }
        ])
        let viewFolderMedia = UIMenu(title: "", options: .displayInline, children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else {
                    completion([])
                    return
                }

                let mediaPath = self.database.getTableAccount(account: self.session.account)?.mediaPath.replacingOccurrences(of: "/", with: "") ?? ""

                let selectMediaFolderAction = UIAction(title: NSLocalizedString("_select_media_folder_", comment: ""), subtitle: mediaPath, image: self.utility.loadImage(named: "folder"), handler: { _ in
                    guard let navigationController = UIStoryboard(name: "NCSelect", bundle: nil).instantiateInitialViewController() as? UINavigationController,
                          let viewController = navigationController.topViewController as? NCSelect else { return }
                    viewController.delegate = media
                    viewController.typeOfCommandView = .select
                    viewController.type = "mediaFolder"
                    viewController.session = self.session
                    viewController.controller = self.controller
                    self.present(navigationController, animated: true)
                })

                completion([selectMediaFolderAction])
            }
        ])

        let playFile = UIAction(title: NSLocalizedString("_play_from_files_", comment: ""), image: utility.loadImage(named: "play.circle")) { _ in
            guard let controller = self.controller else { return }
            media.documentPickerViewController = NCDocumentPickerViewController(controller: controller, isViewerMedia: true, allowsMultipleSelection: false, viewController: media)
        }

        let playURL = UIAction(title: NSLocalizedString("_play_from_url_", comment: ""), image: utility.loadImage(named: "link")) { _ in
            let alert = UIAlertController(title: NSLocalizedString("_valid_video_url_", comment: ""), message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: NSLocalizedString("_cancel_", comment: ""), style: .cancel, handler: nil))
            alert.addTextField(configurationHandler: { textField in
                textField.placeholder = "http://myserver.com/movie.mkv"
            })
            alert.addAction(UIAlertAction(title: NSLocalizedString("_ok_", comment: ""), style: .default, handler: { _ in
                guard let stringUrl = alert.textFields?.first?.text, !stringUrl.isEmpty, let url = URL(string: stringUrl) else {
                    return
                }
                let fileName = url.lastPathComponent
                Task {
                    let metadata = await NCManageDatabaseCreateMetadata().createMetadataAsync(
                        fileName: fileName,
                        ocId: NSUUID().uuidString,
                        serverUrl: "",
                        url: stringUrl,
                        session: self.session,
                        sceneIdentifier: self.controller?.sceneIdentifier)
                    await self.database.addMetadataAsync(metadata)

                    if let vc = await NCViewer().getViewerController(metadata: metadata, delegate: self, viewerTransitionSource: nil) {
                        self.navigationController?.pushViewController(vc, animated: true)
                    }
                }
            }))
            self.present(alert, animated: true)
        }

        let playMenu = UIMenu(title: NSLocalizedString("_play_", comment: ""), image: utility.loadImage(named: "play.circle"), children: NCBrandOptions.shared.disable_play_from_url ? [playFile] : [playFile, playURL])

        let selectAll = UIMenu(title: "", options: .displayInline, children: [
            UIAction(
                title: NSLocalizedString("_select_all_", comment: ""),
                image: utility.loadImage(named: "checkmark.circle.fill"),
                handler: { _ in
                    // Ensure edit mode is enabled so selection is visible
                    if !media.isEditMode {
                        media.setEditMode(true)
                    }

                    // Toggle select all / clear selection
                    if !media.fileSelect.isEmpty, media.dataSource.compactMetadatas.count == media.fileSelect.count {
                        media.fileSelect = []
                    } else {
                        media.fileSelect = media.dataSource.compactMetadatas.compactMap { $0.ocId }
                    }

                    // Update selection count and refresh UI without reloading data source
                    media.tabBarSelect.selectCount = media.fileSelect.count
                    media.collectionViewReloadData()
                }
            )
        ])

        let actionsInEditMode: [UIAction] = [
            UIAction(
                title: NSLocalizedString("_add_to_album_", comment: ""),
                image: utility.loadImage(named: "photo.badge.plus.fill"),
                handler: { _ in
                    guard let controller = self.controller else { return }
                    NCMediaNavigationController.presentExistingAlbums(controller: controller, selectedPhotos: media.fileSelect)
                }
            ),

            UIAction(
                title: NSLocalizedString("_albums_list_new_album_popup_title_", comment: ""),
                image: utility.loadImage(named: "photo.stack.fill"),
                handler: { _ in
                    guard let controller = self.controller else { return }
                    NCMediaNavigationController.presentInputAlbumNameAlert(on: controller) { albumName in
                        NCMediaNavigationController.createNewAlbum(for: albumName, selectedPhotos: media.fileSelect, controller: controller)
                    } onCancel: { }
                }
            )
        ]

        let editModeMenu = UIMenu(
            title: "",
            options: .displayInline,
            children: actionsInEditMode
        )
        return UIMenu(title: "", children: !media.isEditMode ? [select, viewLayoutMenu, viewFolderMedia, playMenu] : [cancel, selectAll, editModeMenu])
    }

    // MARK: - Album related handling
    @objc private func handlePhotosAddedToAlbumNotification(_ notification: Notification) {
        guard let sourceController = notification.object as? NCMainTabBarController,
              sourceController === controller,
              let media = topViewController as? NCMedia else { return }
        media.setEditMode(false)
        Task { @MainActor in
            await media.loadDataSource()
            await media.networkRemoveAll()
            // Searches stop while selecting: look again for new media.
            media.searchNewMedia()
        }
    }

    static func presentInputAlbumNameAlert(
         on viewController: UIViewController,
         onCreate: @escaping (String) -> Void,
         onCancel: @escaping () -> Void
    ) {
        let alert = UIAlertController(
         title: NSLocalizedString("_albums_list_new_album_popup_title_", comment: ""),
         message: NSLocalizedString("_albums_list_new_album_popup_desc_", comment: ""),
         preferredStyle: .alert
        )

        alert.addTextField { textField in
            textField.placeholder = NSLocalizedString("_albums_list_new_album_popup_hint_", comment: "")
        }

        alert.addAction(UIAlertAction(title: NSLocalizedString("_cancel_", comment: ""), style: .default) { _ in
            onCancel()
        })

        alert.addAction(UIAlertAction(title: NSLocalizedString("_create_", comment: ""), style: .default) { _ in
            let text = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            // The same rules as the New album field of the Albums screens.
            if let nameError = AlbumsManager.albumNameError(text) {
                let emptyAlert = UIAlertController(
                    title: NSLocalizedString("_albums_list_new_album_popup_title_", comment: ""),
                    message: nameError,
                    preferredStyle: .alert
                )
                emptyAlert.addAction(UIAlertAction(title: NSLocalizedString("_ok_", comment: ""), style: .default))
                viewController.present(emptyAlert, animated: true)
            } else {
                onCreate(text)
            }
        })

        alert.view.tintColor = NCBrandColor.shared.customer
        viewController.present(alert, animated: true)
    }

     static private func createNewAlbum(for name: String, selectedPhotos: [String], controller: NCMainTabBarController) {
         let loader = NCLoadingAlert.show(on: controller)

         NextcloudKit.shared.createNewAlbum(for: controller.account, albumName: name) { result in
             NCLoadingAlert.hide(loader)
             switch result {
             case .success(let account):
                 Task { @MainActor in
                     do {
                         let resultAlbums = try await AlbumsManager.shared.refreshAlbums(for: account)
                         if let newAlbum = resultAlbums.first(where: { $0.name == name }) {
                             if selectedPhotos.isEmpty {
                                 showAlbumAndNotify(newAlbum, controller: controller)
                             } else {
                                 addPhotosToAlbum(album: newAlbum, selectedPhotos: selectedPhotos, controller: controller)
                             }
                             return
                         }
                     } catch {
                         // The album exists, but without the list its photos cannot be added: say so.
                         if !(error is CancellationError) {
                             await showErrorBanner(windowScene: controller.viewIfLoaded?.window?.windowScene, error: (error as? NKError) ?? NKError(error: error))
                         }
                     }
                     // Leave selection mode and show the albums as they are.
                     NotificationCenter.default.post(name: NCMediaNavigationController.photosAddedToAlbumNotification, object: controller)
                 }

             case .failure(let error):
                 Task {
                     await showErrorBanner(windowScene: controller.viewIfLoaded?.window?.windowScene, error: error)
                 }
             }
         }
     }

    static func presentExistingAlbums(controller: NCMainTabBarController, selectedPhotos: [String]) {
        let viewModel = AlbumsListViewModel(controller: controller)
        let albumListView = AddToAlbumsListView(viewModel: viewModel, controller: controller, onFinish: { selectedAlbum in
            controller.dismiss(animated: true) {
                addPhotosToAlbum(album: selectedAlbum, selectedPhotos: selectedPhotos, controller: controller)
            }
        }, onDismiss: {
            controller.dismiss(animated: true)
        }, onCreateAlbum: {
            controller.dismiss(animated: true) {
                presentInputAlbumNameAlert(on: controller) { albumName in
                    createNewAlbum(for: albumName, selectedPhotos: selectedPhotos, controller: controller)
                } onCancel: { }
            }
        })

        let hostingController = UIHostingController(rootView: albumListView)
        if let sheet = hostingController.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 24
        }
        controller.present(hostingController, animated: true, completion: nil)
    }

    private static func showAlbumAndNotify(_ album: Album, controller: NCMainTabBarController) {
        DispatchQueue.main.async {
            guard controller.viewIfLoaded?.window != nil,
                  album.account == controller.account,
                  let navigationController = controller.viewControllers?.compactMap({ $0 as? NCAlbumsNavigationController }).first,
                  let albumsListController = navigationController.viewControllers.first,
                  let albumsController = UIStoryboard(name: "NCAlbums", bundle: nil)
                    .instantiateInitialViewController() as? AlbumsViewController else {
                return
            }

            albumsController.initialAlbum = album
            navigationController.setViewControllers([albumsListController, albumsController], animated: false)
            controller.selectedViewController = navigationController
            NotificationCenter.default.post(name: photosAddedToAlbumNotification, object: controller)
        }
    }

    static func addPhotosToAlbum(album: Album, selectedPhotos: [String], controller: NCMainTabBarController) {
        if selectedPhotos.isEmpty {
            showAlbumAndNotify(album, controller: controller)
            return
        }

        Task { @MainActor in
            let windowScene = controller.viewIfLoaded?.window?.windowScene
            guard await AlbumsManager.shared.addPhotos(selectedPhotos, to: album, windowScene: windowScene) else { return }
            AlbumsManager.shared.syncAlbums(for: controller.account)
            showAlbumAndNotify(album, controller: controller)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self, name: Self.photosAddedToAlbumNotification, object: nil)
    }
}
