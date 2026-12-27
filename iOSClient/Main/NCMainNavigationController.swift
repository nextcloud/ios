// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2025 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import SwiftUI
import NextcloudKit

class NCMainNavigationController: UINavigationController, UINavigationControllerDelegate {
    let database = NCManageDatabase.shared
    let global = NCGlobal.shared
    let utility = NCUtility()
    let utilityFileSystem = NCUtilityFileSystem()
    let appDelegate = (UIApplication.shared.delegate as? AppDelegate)!

    var controller: NCMainTabBarController? {
        self.tabBarController as? NCMainTabBarController
    }

    var collectionViewCommon: NCCollectionViewCommon? {
        topViewController as? NCCollectionViewCommon
    }

    var trashViewController: NCTrash? {
        topViewController as? NCTrash
    }

    var mediaViewController: NCMedia? {
        topViewController as? NCMedia
    }

    @MainActor
    var session: NCSession.Session {
        NCSession.shared.getSession(controller: controller)
    }

    let menuNavigation = NCContextMenuNavigation()
    var menuPlus: NCContextMenuPlus?

    /// Latest option menu of each navigation item, read when its overflow menu opens. See `setOptionMenu(_:for:)`.
    private let optionMenus = NSMapTable<UINavigationItem, UIMenu>.weakToStrongObjects()
    /// The (…) button of screens that show the option menu as their own item. See `optionMenuItem(_:for:)`.
    private let optionItems = NSMapTable<UINavigationItem, UIBarButtonItem>.weakToStrongObjects()

    lazy var sidebarButtonItem: UIBarButtonItem = {
        let action = UIAction(title: NSLocalizedString("_sidebar_navigation_", comment: ""), image: UIImage(systemName: "sidebar.left")) { [weak self] _ in
            self?.controller?.presentSidebar()
        }
        let item = UIBarButtonItem(image: UIImage(systemName: "sidebar.left"), primaryAction: action)
        item.menuRepresentation = action
        if #available(iOS 27.0, *) {
            item.visibilityPriority = .high
        }
        if #available(iOS 27.1, *) {
            item.axisBehavior = .horizontalOnly
        }
        item.accessibilityLabel = NSLocalizedString("_sidebar_navigation_", comment: "")
        item.accessibilityIdentifier = "openSidebar"
        return item
    }()

    private var isEditingContent: Bool {
        (collectionViewCommon?.isEditMode ?? false) || (trashViewController?.isEditMode ?? false) || (mediaViewController?.isEditMode ?? false)
    }

    private var leadingItems: [UIBarButtonItem] {
        guard let navigationItem = topViewController?.navigationItem else { return [] }
        let items = navigationItem.leadingItemGroups.flatMap { $0.barButtonItems }
        return items.isEmpty ? navigationItem.leftBarButtonItems ?? [] : items
    }

    // MARK: - View Life Cycle

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The sidebar column lines up with this bar, which settles after the tab bar controller's layout.
        if controller?.selectedViewController === self {
            controller?.layoutSidebarRail()
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.delegate = self

        setNavigationBarAppearance()
        setNavigationBarHidden(false, animated: true)

        menuPlus = NCContextMenuPlus(navigationController: self)
        observeNotifications()
    }

    // MARK: - Notifications

    private func observeNotifications() {
        // CAPABILITIES UPDATE
        let serverUpdate = Notification.Name(global.notificationCenterServerDidUpdate)
        NotificationCenter.default.addObserver(forName: serverUpdate, object: nil, queue: nil) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let account = userInfo["account"] as? String else {
                return
            }

            Task { @MainActor [weak self] in
                guard let self,
                      let controller = self.controller,
                      controller.account == account else {
                    return
                }

                let capabilities = await NKCapabilities.shared.getCapabilities(for: account)
                guard controller.account == account else { return }
                // Shares and Team folders in the sidebar column depend on the capabilities.
                controller.updateSidebarRailSelection()
                let session = NCSession.shared.getSession(account: account)

                if capabilities.notification.isEmpty {
                    controller.availableNotifications = false
                } else {
                    _ = await NextcloudKit.shared.getNotificationsAsync(account: account)
                    guard controller.account == account else { return }
                    controller.availableNotifications = true
                }
                guard controller.account == account else { return }
                await self.updateNavigationMenu()
                await self.menuPlus?.create(session: session)
            }
        }

        // REACHABILITY
        let reachability = Notification.Name(global.notificationCenterNetworkReachability)
        NotificationCenter.default.addObserver(forName: reachability, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }

                await self.menuPlus?.create(session: session)
            }
        }
    }

    // MARK: - Navigation

    func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        if #available(iOS 27.0, *),
           viewController is NCCollectionViewCommon || viewController is NCMedia || viewController is AlbumsViewController ||
           viewController is NCTrash || viewController is NCActivity || viewController is UIHostingController<TransfersView> {
            viewController.navigationItem.navigationBarMinimization.minimizationBehavior = .never
        }

        menuPlus?.updatePlusButtonVisibility(for: viewController)
        Task { @MainActor in
            setNavigationBarAppearance()
            await updateNavigationMenu()
            configureSidebarButton()
        }
    }

    // MARK: - Right

    @MainActor
    func setNavigationRightItems() async {
        // COLLECTION EDIT MODE
        if let collectionViewCommon, collectionViewCommon.isEditMode {
            collectionViewCommon.tabBarSelect?.update(fileSelect: collectionViewCommon.fileSelect, metadatas: collectionViewCommon.getSelectedMetadatas(), userId: session.userId)
            collectionViewCommon.tabBarSelect?.show()
            // SEARCH (OFF)
            collectionViewCommon.navigationItem.searchController = nil

            setCancelButton(for: collectionViewCommon.navigationItem) {
                Task {
                    await collectionViewCommon.setEditMode(false)
                }
            }
            return
        }

        // TRASH EDIT MODE
        if let trashViewController, trashViewController.isEditMode {
            trashViewController.tabBarSelect.update(selectOcId: [])
            trashViewController.tabBarSelect.show()

            setCancelButton(for: trashViewController.navigationItem) {
                trashViewController.setEditMode(false)
            }
            return
        }

        // NORMAL MODE
        trashViewController?.tabBarSelect?.hide()
        collectionViewCommon?.tabBarSelect?.hide()
        // SEARCH (ON)
        collectionViewCommon?.navigationItem.searchController = collectionViewCommon?.searchController
        await updateNavigationMenu()
    }

    private func setCancelButton(for navigationItem: UINavigationItem, action: @escaping () -> Void) {
        let cancel = UIBarButtonItem(image: UIImage(systemName: "xmark"), style: .plain) {
            action()
        }
        cancel.accessibilityLabel = NSLocalizedString("_cancel_", comment: "")
        navigationItem.additionalOverflowItems = nil
        navigationItem.pinnedTrailingGroup = nil
        navigationItem.trailingItemGroups = [UIBarButtonItemGroup(barButtonItems: [cancel], representativeItem: nil)]
    }

    @MainActor
    func updateNavigationMenu() async {
        guard let topViewController else {
            return
        }

        guard !isEditingContent,
              !(topViewController is NCViewerPDF),
              !(topViewController is NCViewerRichdocuments),
              !(topViewController is NCViewerDirectEditing)
        else {
            return
        }

        let menu = await createOptionMenu()
        guard self.topViewController === topViewController, !isEditingContent else { return }
        let navigationItem = topViewController.navigationItem
        if let menu, let plusItem = menuPlus?.plusItem(for: topViewController) {
            layoutTrailingItems(menu: menu, plusItem: plusItem, in: navigationItem)
        } else {
            setOptionMenu(menu, for: navigationItem)
            navigationItem.trailingItemGroups = []
            navigationItem.pinnedTrailingGroup = nil
        }
    }

    func createOptionMenu() async -> UIMenu? { return nil }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        // Traits such as the vertical bar edge are up to date only once the transition ends.
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            self?.layoutTrailingItems()
        }
    }

    private func layoutTrailingItems() {
        guard let topViewController, !isEditingContent,
              let menu = optionMenus.object(forKey: topViewController.navigationItem),
              let plusItem = menuPlus?.plusItem(for: topViewController) else {
            return
        }
        layoutTrailingItems(menu: menu, plusItem: plusItem, in: topViewController.navigationItem)
    }

    /// Places the (…) and the (+) as two separate buttons, the (+) after the (…).
    ///
    /// The pinned group sits on the trailing edge and never moves to the overflow menu. In a
    /// horizontal bar the trailing edge is on the right, so the (+) is pinned; in the vertical bar
    /// it is the top, so the (…) is pinned there instead. In landscape both buttons stay in the
    /// top bar, on the right: in the vertical bar they would squeeze the tabs into one button.
    private func layoutTrailingItems(menu: UIMenu, plusItem: UIBarButtonItem, in navigationItem: UINavigationItem) {
        var hasVerticalBar = false
        if #available(iOS 27.1, *) {
            hasVerticalBar = traitCollection.verticalBarEdge != .unspecified
        }
        guard hasVerticalBar else {
            // Without a vertical bar the (…) is UIKit's own overflow button: the bar removes a
            // trailing group when a long title needs the room, but never its overflow button.
            setOptionMenu(menu, for: navigationItem)
            if !navigationItem.trailingItemGroups.isEmpty {
                navigationItem.trailingItemGroups = []
            }
            if navigationItem.pinnedTrailingGroup?.barButtonItems != [plusItem] {
                navigationItem.pinnedTrailingGroup = UIBarButtonItemGroup(barButtonItems: [plusItem], representativeItem: nil)
            }
            return
        }

        // UIKit always draws its overflow button last in the vertical bar, so there the option menu
        // gets its own (…) button with the (+) after it. Each group is drawn as its own button.
        let optionItem = optionMenuItem(menu, for: navigationItem)
        let size = view.window?.bounds.size ?? view.bounds.size
        let isLandscape = size.width > size.height
        if #available(iOS 27.1, *) {
            let behavior: UIBarButtonItem.AxisBehavior = isLandscape ? .horizontalOnly : .automatic
            optionItem.axisBehavior = behavior
            plusItem.axisBehavior = behavior
        }
        let trailingItem = isLandscape ? optionItem : plusItem
        let pinnedItem = isLandscape ? plusItem : optionItem
        if navigationItem.trailingItemGroups.first?.barButtonItems != [trailingItem] {
            navigationItem.trailingItemGroups = [UIBarButtonItemGroup(barButtonItems: [trailingItem], representativeItem: nil)]
        }
        if navigationItem.pinnedTrailingGroup?.barButtonItems != [pinnedItem] {
            navigationItem.pinnedTrailingGroup = UIBarButtonItemGroup(barButtonItems: [pinnedItem], representativeItem: nil)
        }
    }

    func updateMenuOption() async {
        guard let topViewController, optionMenus.object(forKey: topViewController.navigationItem) != nil else { return }
        let menu = await createOptionMenu()
        let navigationItem = topViewController.navigationItem
        guard self.topViewController === topViewController, optionMenus.object(forKey: navigationItem) != nil else { return }
        if optionItems.object(forKey: navigationItem) != nil {
            if let menu {
                optionMenus.setObject(menu, forKey: navigationItem)
            }
        } else {
            setOptionMenu(menu, for: navigationItem)
        }
    }

    /// Shares UIKit's overflow button with navigation items that no longer fit in the bar.
    ///
    /// Replacing `additionalOverflowItems` closes the overflow menu if the user has it open,
    /// and the option menu is rebuilt on every data reload. So the overflow element is installed
    /// once and reads the latest menu from `optionMenus` each time it opens.
    func setOptionMenu(_ menu: UIMenu?, for navigationItem: UINavigationItem) {
        guard let menu else {
            optionMenus.removeObject(forKey: navigationItem)
            navigationItem.additionalOverflowItems = nil
            return
        }

        let isInstalled = navigationItem.additionalOverflowItems != nil && optionMenus.object(forKey: navigationItem) != nil
        optionMenus.setObject(menu, forKey: navigationItem)
        guard !isInstalled else {
            return
        }

        navigationItem.additionalOverflowItems = deferredOptionMenu(for: navigationItem)
    }

    /// Returns the option menu as a (…) button of its own, for screens that place items after it.
    func optionMenuItem(_ menu: UIMenu, for navigationItem: UINavigationItem) -> UIBarButtonItem {
        optionMenus.setObject(menu, forKey: navigationItem)
        navigationItem.additionalOverflowItems = nil
        if let item = optionItems.object(forKey: navigationItem) {
            return item
        }
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [deferredOptionMenu(for: navigationItem)]))
        item.accessibilityLabel = NSLocalizedString("_more_", comment: "")
        optionItems.setObject(item, forKey: navigationItem)
        return item
    }

    private func deferredOptionMenu(for navigationItem: UINavigationItem) -> UIDeferredMenuElement {
        UIDeferredMenuElement.uncached { [weak self, weak navigationItem] completion in
            guard let navigationItem,
                  let menu = self?.optionMenus.object(forKey: navigationItem) else {
                completion([])
                return
            }
            completion(menu.children)
        }
    }

    // MARK: - Left

    func setNavigationLeftItems() async {
        configureSidebarButton()
    }

    func configureSidebarButton() {
        // Replacing the leading items rebuilds their views, which closes an open menu (for example
        // the account switcher when the loading spinner starts or stops), so wait until it is closed.
        NCMenuPresentationMonitor.shared.performWhenNoMenuVisible(for: self) { [weak self] in
            self?.updateLeadingItems()
        }
    }

    /// Rebuilds the leading items from the current state. Call `configureSidebarButton()`, which waits for open menus.
    func updateLeadingItems() {
        guard let navigationItem = topViewController?.navigationItem else { return }
        var items = leadingItems
        items.removeAll { $0 === sidebarButtonItem }
        // Rebuild loading from its state so repeated updates cannot duplicate or retain a stopped spinner.
        let albums = topViewController as? AlbumsViewController
        let loadingItem = collectionViewCommon?.serverDataActivityBarButtonItem ?? trashViewController?.serverDataActivityBarButtonItem ?? albums?.serverDataActivityBarButtonItem
        let loadingIndicator = collectionViewCommon?.serverDataActivityIndicator ?? trashViewController?.serverDataActivityIndicator ?? albums?.serverDataActivityIndicator
        items.removeAll { $0 === loadingItem }
        let isFiles = topViewController is NCFiles
        if isFiles || topViewController === viewControllers.first,
           let controller,
           !controller.showsSidebarRail,
           !isEditingContent {
            items.insert(sidebarButtonItem, at: 0)
            if isFiles {
                navigationItem.leftItemsSupplementBackButton = true
            }
        }
        if albums != nil {
            navigationItem.leftItemsSupplementBackButton = true
        }
        if let loadingItem, loadingIndicator?.isAnimating == true {
            items.append(loadingItem)
        }
        // Each item can move independently into UIKit's overflow menu.
        navigationItem.leadingItemGroups = items.map { item in
            UIBarButtonItemGroup(barButtonItems: [item], representativeItem: nil)
        }
    }

    /// Changes the tint color of a specific left bar button item identified by tag.
    /// - Parameters:
    ///   - tag: The tag used to identify the UIBarButtonItem.
    ///   - color: The UIColor to be applied.
    @MainActor
    func setLeftItemColor(tag: Int, to color: UIColor) {
        guard let item = leadingItems.first(where: { $0.tag == tag }) else { return }

        applyTint(item, color: color)
    }

    /// Changes the tint color of all left bar button items currently visible
    /// in the topViewController's navigation item.
    /// - Parameter color: The UIColor to be applied.
    @MainActor
    func setAllLeftItemsColor(_ color: UIColor) {
        for item in leadingItems {
            applyTint(item, color: color)
        }
    }

    // MARK: - Tint helpers

    /// Applies a tint color to a given UIButton, handling both UIButton.Configuration
    /// and legacy setup with SF Symbols or titles.
    /// - Parameters:
    ///   - button: The UIButton to apply the color.
    ///   - color: The UIColor to be applied.
    @MainActor
    private func applyTint(_ button: UIButton, color: UIColor) {
        if var cfg = button.configuration {
            cfg.baseForegroundColor = color
            button.configuration = cfg
        } else {
            button.tintColor = color
            button.setTitleColor(color, for: .normal)
        }
    }

    @MainActor
    private func applyTint(_ item: UIBarButtonItem, color: UIColor) {
        if let button = item.customView as? UIButton {
            applyTint(button, color: color)
        } else {
            item.tintColor = color
        }
    }

    /// Updates the tint color of the system overflow and currently visible right bar buttons.
    /// - Parameter color: The UIColor to be applied to all right bar button items.
    @MainActor
    func updateRightBarButtonsTint(to color: UIColor) {
        navigationBar.tintColor = color

        if let visibleItems = topViewController?.navigationItem.rightBarButtonItems {
            for item in visibleItems {
                applyTint(item, color: color)
            }
        }
    }
}
