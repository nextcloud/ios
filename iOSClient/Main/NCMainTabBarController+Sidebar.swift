// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

extension NCMainTabBarController {
    func presentSidebar() {
        if sidebarHostingController != nil {
            NotificationCenter.default.post(name: NCSidebarView.closeRequested, object: self)
            return
        }
        guard presentedViewController == nil else { return }

        let hostingController = UIHostingController(rootView: makeSidebarView())
        hostingController.view.backgroundColor = .clear
        hostingController.view.accessibilityViewIsModal = true
        // Keep the overlay outside UITabBarController's child controllers.
        // SwiftUI handles the panel animation; UIKit only presents the transparent layer.
        hostingController.modalPresentationStyle = .overFullScreen
        sidebarHostingController = hostingController
        present(hostingController, animated: false)
    }

    /// Builds the overlay sidebar shared by all devices.
    func makeSidebarView(isDocked: Bool = false) -> NCSidebarView {
        NCSidebarView(account: account, controllerIdentifier: ObjectIdentifier(self), isDocked: isDocked, onClose: { [weak self] in
            if isDocked {
                self?.setSidebarRailExpanded(false)
            } else {
                self?.removeSidebar()
            }
        }, openSettings: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarSettings()
        }, openAssistant: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarAssistant()
        }, openNotifications: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarNotifications()
        }, openFiles: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarFiles(personalFilesOnly: false)
        }, openPersonalFiles: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarFiles(personalFilesOnly: true)
        }, openRecent: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarCollection(storyboard: "NCRecent")
        }, openShares: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarCollection(storyboard: "NCShares")
        }, openGroupfolders: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarCollection(storyboard: "NCGroupfolders")
        }, openTransfers: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarTransfers()
        }, openOffline: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarCollection(storyboard: "NCOffline")
        }, openTrash: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarCollection(storyboard: "NCTrash")
        }, openAutoUpload: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarAutoUpload()
        }, openScannedImages: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarScannedImages()
        }, openExternalSite: { [weak self] url, title, identifier in
            self?.removeSidebar()
            self?.openSidebarExternalSite(url: url, title: title, identifier: identifier)
        }, openApp: { [weak self] url, fallbackUrl in
            self?.removeSidebar()
            self?.openSidebarApp(url: url, fallbackUrl: fallbackUrl)
        }, navigationBarCenterY: { [weak self] in
            self?.sidebarNavigationBarCenterY()
        }, usesExpandedPhonePortrait: { [weak self] in
            self?.sidebarUsesExpandedPhonePortrait ?? false
        }, windowSafeAreaLeadingInset: { [weak self] in
            self?.view.window?.safeAreaInsets.left ?? 0
        }, currentSelection: { [weak self] in
            self?.sidebarSelectionIdentifier()
        })
    }

    /// Identify the visible section, including Files' current personal filter.
    func sidebarSelectionIdentifier() -> String? {
        guard selectedIndex == 0,
              let root = currentNavigationController()?.viewControllers.first else { return nil }
        if let identifier = root.restorationIdentifier, identifier.hasPrefix("sidebarExternalSite-") { return identifier }
        switch root {
        case let files as NCFiles:
            return files.personalFilesOnly ? "sidebarPersonalFiles" : "sidebarFiles"
        case is NCRecent:
            return "sidebarRecent"
        case is NCShares:
            return "sidebarShares"
        case is NCGroupfolders:
            return "sidebarGroupfolders"
        case is NCOffline:
            return "sidebarOffline"
        case is NCTrash:
            return "sidebarTrash"
        case is UIHostingController<TransfersView>:
            return "sidebarTransfers"
        default:
            return nil
        }
    }

    /// Expanded portrait phones use regular width; ordinary iPhones remain compact.
    private var sidebarUsesExpandedPhonePortrait: Bool {
        guard UIDevice.current.userInterfaceIdiom == .phone,
              view.traitCollection.horizontalSizeClass == .regular,
              let window = view.window else { return false }
        return window.bounds.height > window.bounds.width
    }

    /// Measure the visible button row in the panel's safe content coordinates.
    /// Bar-item identifiers are not necessarily forwarded to their rendered views.
    /// Use public control types and accessibility traits, with the bar as fallback.
    private func sidebarNavigationBarCenterY() -> CGFloat? {
        guard let navigationController = currentNavigationController(),
              !navigationController.isNavigationBarHidden else { return nil }
        let hostingView = (sidebarHostingController ?? sidebarDockedController)?.viewIfLoaded
        let bar = navigationController.navigationBar
        guard let hostingView, let window = hostingView.window,
              bar.window === window, !bar.isHidden, !bar.bounds.isEmpty else { return nil }
        let buttonFrames = sidebarNavigationButtonFrames(in: bar, navigationBar: bar)
        let centers = buttonFrames.map(\.midY).sorted()
        // The median avoids favoring either the leading or trailing button group.
        let barCenterY = centers.isEmpty ? bar.bounds.midY : centers[centers.count / 2]
        let safeTop = sidebarUsesExpandedPhonePortrait ? 0 : hostingView.safeAreaInsets.top
        let centerY = bar.convert(CGPoint(x: bar.bounds.midX, y: barCenterY), to: hostingView).y - safeTop

        return centerY
    }

    private func sidebarNavigationButtonFrames(in view: UIView, navigationBar: UINavigationBar) -> [CGRect] {
        guard !view.isHidden, view.alpha > 0 else { return [] }
        if view is UIControl, view is UIButton || view.accessibilityTraits.contains(.button) {
            let frame = view.convert(view.bounds, to: navigationBar)
            if !frame.isEmpty, navigationBar.bounds.contains(frame) {
                return [frame]
            }
        }
        return view.subviews.flatMap { subview in
            sidebarNavigationButtonFrames(in: subview, navigationBar: navigationBar)
        }
    }

    private func removeSidebar() {
        guard let hostingController = sidebarHostingController else { return }
        hostingController.dismiss(animated: false)
        sidebarHostingController = nil
    }

    func openSidebarSettings() {
        let settingsView = NCSettingsView(model: NCSettingsModel(controller: self))
        let hostingController = UIHostingController(rootView: settingsView)
        hostingController.title = NSLocalizedString("_settings_", comment: "")
        hostingController.navigationItem.largeTitleDisplayMode = .never
        let navigationController = UINavigationController(rootViewController: hostingController)
        navigationController.setNavigationBarAppearance()
        hostingController.navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak navigationController] _ in
                navigationController?.dismiss(animated: true)
            }
        )
        hostingController.navigationItem.rightBarButtonItem?.accessibilityLabel = NSLocalizedString("_close_", comment: "")
        navigationController.modalPresentationStyle = .pageSheet
        present(navigationController, animated: true)
    }

    private func openSidebarAssistant() {
        guard let navigationController = currentNavigationController() else { return }
        let inputModel = NCAssistantInputModel()
        let assistant = NCAssistant(
            assistantModel: NCAssistantModel(controller: self, inputModel: inputModel),
            chatModel: NCAssistantChatModel(controller: self, inputModel: inputModel),
            conversationsModel: NCAssistantChatConversationsModel(controller: self)
        )
        navigationController.present(UIHostingController(rootView: assistant), animated: true)
    }

    private func openSidebarNotifications() {
        guard let presenter = currentNavigationController(),
              let navigationController = UIStoryboard(name: "NCNotification", bundle: nil).instantiateInitialViewController() as? UINavigationController,
              let notificationsController = navigationController.topViewController as? NCNotification else { return }
        notificationsController.modalPresentationStyle = .pageSheet
        notificationsController.session = NCSession.shared.getSession(controller: self)
        presenter.present(navigationController, animated: true)
    }

    /// Opens installed companion apps, falling back to their App Store page.
    private func openSidebarApp(url: String, fallbackUrl: String?) {
        guard let appUrl = URL(string: url) else { return }
        if let fallbackUrl, !UIApplication.shared.canOpenURL(appUrl) {
            guard let storeUrl = URL(string: fallbackUrl) else { return }
            UIApplication.shared.open(storeUrl)
        } else {
            UIApplication.shared.open(appUrl)
        }
    }

    private func openSidebarExternalSite(url: String, title: String, identifier: Int) {
        guard url.contains("//"),
              let encodedUrl = url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let browserController = UIStoryboard(name: "NCBrowserWeb", bundle: nil).instantiateInitialViewController() as? NCBrowserWeb else { return }
        browserController.urlBase = encodedUrl
        browserController.titleBrowser = title
        browserController.isHiddenButtonExit = true
        browserController.restorationIdentifier = "sidebarExternalSite-\(identifier)"
        selectSidebarDestination(NCMainNavigationController(rootViewController: browserController))
    }

    func openSidebarAutoUpload() {
        let autoUploadView = NCAutoUploadView(model: NCAutoUploadModel(controller: self),
                                              albumModel: AlbumModel(controller: self))
            .environment(NCAutoUploadCounter())
        let hostingController = UIHostingController(rootView: autoUploadView)
        hostingController.title = NSLocalizedString("_auto_upload_folder_", comment: "")
        hostingController.navigationItem.largeTitleDisplayMode = .never
        let navigationController = UINavigationController(rootViewController: hostingController)
        navigationController.setNavigationBarAppearance()
        hostingController.navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "xmark"),
            primaryAction: UIAction { [weak navigationController] _ in
                navigationController?.dismiss(animated: true)
            }
        )
        hostingController.navigationItem.rightBarButtonItem?.accessibilityLabel = NSLocalizedString("_close_", comment: "")
        navigationController.modalPresentationStyle = .pageSheet
        present(navigationController, animated: true)
    }

    private func openSidebarScannedImages() {
        guard let navigationController = UIStoryboard(name: "NCScan", bundle: nil).instantiateInitialViewController(),
              let scanController = navigationController.topMostViewController() as? NCScan else { return }
        scanController.controller = self
        navigationController.modalPresentationStyle = .pageSheet
        present(navigationController, animated: true)
    }

    func openSidebarCollection(storyboard: String) {
        guard let viewController = UIStoryboard(name: storyboard, bundle: nil).instantiateInitialViewController() else { return }
        let navigationController: NCMainNavigationController
        switch viewController {
        case is NCRecent:
            navigationController = NCRecentNavigationController(rootViewController: viewController)
        case is NCShares:
            navigationController = NCSharesNavigationController(rootViewController: viewController)
        case is NCGroupfolders:
            navigationController = NCGroupfoldersNavigationController(rootViewController: viewController)
        case is NCOffline:
            navigationController = NCOfflineNavigationController(rootViewController: viewController)
        case is NCTrash:
            navigationController = NCTrashNavigationController(rootViewController: viewController)
        default:
            return
        }
        selectSidebarDestination(navigationController)
    }

    func openSidebarTransfers() {
        let transfersView = TransfersView(session: NCSession.shared.getSession(controller: self))
        let hostingController = UIHostingController(rootView: transfersView)
        hostingController.title = NSLocalizedString("_transfers_", comment: "")
        hostingController.navigationItem.largeTitleDisplayMode = .never
        let navigationController = NCMainNavigationController(rootViewController: hostingController)
        selectSidebarDestination(navigationController)
    }
}

// Reserve a narrow leading strip for sidebar opening at the navigation root.
// Nested screens retain their standard interactive back gesture.
extension NCMainTabBarController: UIGestureRecognizerDelegate {
    func configureSidebarGesture() {
        sidebarOpeningGesture.addTarget(self, action: #selector(handleSidebarPan(_:)))
        sidebarOpeningGesture.maximumNumberOfTouches = 1
        sidebarOpeningGesture.delaysTouchesBegan = true
        sidebarOpeningGesture.cancelsTouchesInView = true
        sidebarOpeningGesture.delegate = self
        view.addGestureRecognizer(sidebarOpeningGesture)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === sidebarOpeningGesture else { return true }
        if showsSidebarRail {
            // Dragging the narrow column opens the sidebar over the content;
            // the expanded sidebar is already beside it.
            guard sidebarHostingController == nil, sidebarDockedController == nil, presentedViewController == nil else { return false }
            return touch.location(in: view).x <= view.safeAreaInsets.left + Self.sidebarRailWidth
        }
        guard sidebarHostingController == nil,
              presentedViewController == nil,
              let navigationController = currentNavigationController() as? NCMainNavigationController,
              navigationController.viewControllers.count == 1,
              let topViewController = navigationController.topViewController,
              topViewController.presentedViewController == nil,
              topViewController.navigationItem.leadingItemGroups.flatMap({ $0.barButtonItems })
                .contains(where: { $0 === navigationController.sidebarButtonItem }) else { return false }
        // Include the safe margin on phones with a landscape camera area.
        return touch.location(in: view).x <= view.safeAreaInsets.left + 32
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
        guard gestureRecognizer === sidebarOpeningGesture, event.type == .touches else { return true }
        let touches = event.allTouches ?? []
        if touches.count > 1 {
            sidebarOpeningGestureSawMultitouch = true
        } else if touches.allSatisfy({ $0.phase == .began }) {
            // A new touch sequence starts.
            sidebarOpeningGestureSawMultitouch = false
        }
        return true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === sidebarOpeningGesture else { return true }
        // A pinch, not a swipe from the edge.
        guard !sidebarOpeningGestureSawMultitouch else { return false }
        let velocity = sidebarOpeningGesture.velocity(in: view)
        return velocity.x > abs(velocity.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // Cell selection and scrolling must wait until the opening swipe is ruled out.
        gestureRecognizer === sidebarOpeningGesture
    }

    @objc private func handleSidebarPan(_ gesture: UIPanGestureRecognizer) {
        guard gesture.state == .began else { return }
        presentSidebar()
    }
}

// MARK: - Sidebar rail

// On iPad, and on an iPhone Duo opened flat, the sidebar stays on screen as a narrow
// column of icons, like Safari's vertical tabs: the content moves aside by the column's width.
// The round button at the bottom expands it into the normal sidebar, which then stays beside
// the content instead of over it; pressed again, it shrinks back to the column.
// The swipe from the leading edge still opens the sidebar over the content.
extension NCMainTabBarController {
    static let sidebarRailWidth: CGFloat = 64
    private static let sidebarDockedWidth: CGFloat = 320
    /// The room the content keeps beside the expanded sidebar. With less (an iPad or a Duo in portrait),
    /// the system tab bar and the navigation bar no longer fit beside it.
    private static let sidebarDockedMinimumContentWidth: CGFloat = 600
    private static let sidebarRailButtonSize: CGFloat = 48
    private static let sidebarRailExpandTag = 0x5241494C

    /// Whether the expanded sidebar fits beside the content; otherwise only the column is offered.
    private var sidebarDockFits: Bool {
        let windowLeadingInset = view.safeAreaInsets.left - additionalSafeAreaInsets.left
        return view.bounds.width - Self.sidebarDockedWidth - windowLeadingInset >= Self.sidebarDockedMinimumContentWidth
    }

    var showsSidebarRail: Bool {
        // Always on iPad. On iPhone, only when it is regular both ways, as a Duo opened flat:
        // a large iPhone in landscape is compact in height.
        switch traitCollection.userInterfaceIdiom {
        case .pad:
            return true
        case .phone:
            return traitCollection.horizontalSizeClass == .regular && traitCollection.verticalSizeClass == .regular
        default:
            return false
        }
    }

    private var sidebarRailExpandButton: UIView? {
        view.viewWithTag(Self.sidebarRailExpandTag)
    }

    /// Shows or hides the column and moves every tab's content aside by its width.
    /// Runs again when Browse gets another navigation controller, which starts without the inset.
    func updateSidebarRail() {
        guard isViewLoaded else { return }
        let showsRail = showsSidebarRail
        if showsRail, sidebarRailView == nil {
            let rail = makeSidebarRail()
            let expandButton = makeSidebarRailExpandButton()
            if tabBar.superview === view {
                view.insertSubview(rail, belowSubview: tabBar)
                view.insertSubview(expandButton, belowSubview: tabBar)
            } else {
                view.addSubview(rail)
                view.addSubview(expandButton)
            }
            sidebarRailView = rail
        }
        // Where it no longer fits, the expanded sidebar gives way to the column, and the saved
        // choice brings it back where it fits again: at launch, or after a rotation or a fold.
        let dockFits = showsRail && view.window != nil && sidebarDockFits
        if sidebarDockedController != nil, !showsRail || (view.window != nil && !sidebarDockFits) {
            removeDockedSidebar()
        } else if dockFits, sidebarDockedController == nil, NCPreferences().sidebarExpanded {
            showDockedSidebar(animated: false)
            return
        }
        sidebarRailView?.isHidden = !showsRail
        // The expanded sidebar covers the column: fade it out and keep VoiceOver from reading it twice.
        sidebarRailView?.alpha = sidebarDockedController != nil ? 0 : 1
        sidebarRailView?.accessibilityElementsHidden = sidebarDockedController != nil
        // Where the expanded sidebar does not fit beside the content, only the column is offered.
        sidebarRailExpandButton?.isHidden = !dockFits

        // Each tab moves aside by the column's width, while the tab bar keeps its place, as today.
        // The expanded sidebar also moves the tab bar controller by the rest of its width,
        // so that on iPad the tab bar at the top centers in the room left beside it.
        let railInset = showsRail ? Self.sidebarRailWidth : 0
        for child in viewControllers ?? [] where child.additionalSafeAreaInsets.left != railInset {
            child.additionalSafeAreaInsets.left = railInset
        }
        let dockedInset = showsRail && sidebarDockedController != nil ? Self.sidebarDockedWidth - Self.sidebarRailWidth : 0
        if additionalSafeAreaInsets.left != dockedInset {
            additionalSafeAreaInsets.left = dockedInset
        }
        // The column replaces the navigation bar's sidebar button.
        for case let navigationController as NCMainNavigationController in viewControllers ?? [] {
            navigationController.configureSidebarButton()
        }
        updateSidebarRailSelection()
        view.setNeedsLayout()
    }

    /// Expands the column into the normal sidebar beside the content, or shrinks it back.
    func toggleSidebarRail() {
        // The button is hidden where the expanded sidebar does not fit.
        guard sidebarDockedController != nil || sidebarDockFits else { return }
        setSidebarRailExpanded(sidebarDockedController == nil)
    }

    private func setSidebarRailExpanded(_ expanded: Bool) {
        // Kept for the next launch, and for when a Duo opens flat again.
        NCPreferences().sidebarExpanded = expanded
        if expanded {
            showDockedSidebar(animated: true)
        } else {
            removeDockedSidebar()
        }
    }

    private func showDockedSidebar(animated: Bool) {
        guard sidebarDockedController == nil else { return }
        // Only one sidebar at a time: one opened over the content, say in portrait, gives way to this one.
        removeSidebar()
        let hostingController = UIHostingController(rootView: makeSidebarView(isDocked: true))
        hostingController.view.backgroundColor = .clear
        // It sits beside the content like the column: the keyboard must not squeeze it.
        hostingController.safeAreaRegions = .container
        // Only the view is added: UITabBarController drops child controllers that are not tabs
        // whenever Browse switches to another destination.
        if let expandButton = sidebarRailExpandButton {
            view.insertSubview(hostingController.view, belowSubview: expandButton)
        } else {
            view.addSubview(hostingController.view)
        }
        sidebarDockedController = hostingController
        layoutSidebarRail()
        // Start off screen, then slide in together with the content.
        if animated {
            hostingController.view.transform = CGAffineTransform(translationX: -hostingController.view.bounds.width, y: 0)
        }
        animateSidebarRailChange(animated: animated) {
            hostingController.view.transform = .identity
        }
    }

    private func removeDockedSidebar() {
        guard let hostingController = sidebarDockedController else { return }
        sidebarDockedController = nil
        animateSidebarRailChange {
            hostingController.view.transform = CGAffineTransform(translationX: -hostingController.view.bounds.width, y: 0)
        } completion: {
            hostingController.view.removeFromSuperview()
        }
    }

    /// Moves the sidebar and the content in one animation, so they stay in step.
    private func animateSidebarRailChange(animated: Bool = true, _ sidebarChange: @escaping () -> Void, completion: (() -> Void)? = nil) {
        (sidebarRailExpandButton as? UIButton)?.configuration?.image = UIImage(systemName: sidebarDockedController != nil
            ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        let animations = {
            sidebarChange()
            self.updateSidebarRail()
            self.view.layoutIfNeeded()
        }
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            animations()
            completion?()
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState], animations: animations) { _ in
            completion?()
        }
    }

    func layoutSidebarRail() {
        guard showsSidebarRail, let rail = sidebarRailView,
              let stack = rail.subviews.first(where: { $0 is UIStackView }) ?? (rail as? UIVisualEffectView)?.contentView.subviews.first(where: { $0 is UIStackView }),
              let expandButton = sidebarRailExpandButton else { return }
        // The column sits in the room the expanded sidebar's inset makes: measure from the window's own margin.
        var safe = view.safeAreaInsets
        safe.left -= additionalSafeAreaInsets.left
        rail.frame = CGRect(x: 0, y: 0, width: Self.sidebarRailWidth + safe.left, height: view.bounds.height)
        if let dockedView = sidebarDockedController?.view {
            // Bounds and center, not frame: the view may be mid-slide with a transform.
            dockedView.bounds = CGRect(x: 0, y: 0, width: Self.sidebarDockedWidth + safe.left, height: view.bounds.height)
            dockedView.center = CGPoint(x: dockedView.bounds.midX, y: dockedView.bounds.midY)
        }
        let columnX = safe.left + (Self.sidebarRailWidth - Self.sidebarRailButtonSize) / 2
        expandButton.frame = CGRect(x: columnX, y: view.bounds.height - safe.bottom - Self.sidebarRailButtonSize - 12,
                                    width: Self.sidebarRailButtonSize, height: Self.sidebarRailButtonSize)
        // Line the first section up with the navigation bar, as Safari does with its toolbar.
        var top = safe.top + 8
        if let navigationController = selectedViewController as? UINavigationController,
           !navigationController.isNavigationBarHidden {
            let bar = navigationController.navigationBar
            bar.layoutIfNeeded()
            let centers = sidebarNavigationButtonFrames(in: bar, navigationBar: bar).map(\.midY).sorted()
            let barCenterY = centers.isEmpty ? bar.bounds.midY : centers[centers.count / 2]
            top = bar.convert(CGPoint(x: 0, y: barCenterY), to: view).y - Self.sidebarRailButtonSize / 2
        }
        let size = stack.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        stack.frame = CGRect(x: safe.left + (Self.sidebarRailWidth - size.width) / 2, y: top, width: size.width, height: size.height)
    }

    func updateSidebarRailSelection() {
        // Like the sidebar, show Shares and Team folders only when the server offers them.
        let capabilities = NCNetworking.shared.capabilities[account]
        sidebarRailButtons["sidebarShares"]?.isHidden = !(capabilities?.fileSharingApiEnabled ?? false)
        sidebarRailButtons["sidebarGroupfolders"]?.isHidden = !(capabilities?.groupfoldersEnabled ?? false)
        sidebarRailView?.setNeedsLayout()
        view.setNeedsLayout()
        let selected = sidebarSelectionIdentifier()
        for (identifier, button) in sidebarRailButtons {
            var configuration = button.configuration
            configuration?.background.backgroundColor = identifier == selected ? .tertiarySystemFill : .clear
            button.configuration = configuration
        }
    }

    /// The column uses the same glass as the sidebar it expands into.
    private func makeSidebarRail() -> UIView {
        let rail: UIVisualEffectView
        if #available(iOS 26.0, *) {
            rail = UIVisualEffectView(effect: UIGlassEffect())
        } else {
            rail = UIVisualEffectView(effect: UIBlurEffect(style: .systemThickMaterial))
        }

        let destinations: [(identifier: String, systemImage: String, title: String, action: () -> Void)] = [
            ("sidebarFiles", "folder", "_all_files_", { [weak self] in self?.openSidebarFiles(personalFilesOnly: false) }),
            ("sidebarPersonalFiles", "person", "_personal_files_", { [weak self] in self?.openSidebarFiles(personalFilesOnly: true) }),
            ("sidebarRecent", "clock.arrow.circlepath", "_recent_", { [weak self] in self?.openSidebarCollection(storyboard: "NCRecent") }),
            ("sidebarShares", "person.badge.plus", "_list_shares_", { [weak self] in self?.openSidebarCollection(storyboard: "NCShares") }),
            ("sidebarGroupfolders", "folder.badge.person.crop", "_group_folders_", { [weak self] in self?.openSidebarCollection(storyboard: "NCGroupfolders") }),
            ("sidebarOffline", "arrow.down.circle.dotted", "_offline_files_", { [weak self] in self?.openSidebarCollection(storyboard: "NCOffline") }),
            ("sidebarTrash", "trash", "_trash_view_", { [weak self] in self?.openSidebarCollection(storyboard: "NCTrash") }),
            ("sidebarTransfers", "arrow.left.arrow.right", "_transfers_", { [weak self] in self?.openSidebarTransfers() })
        ]
        var buttons: [UIView] = []
        sidebarRailButtons = [:]
        for destination in destinations {
            let button = makeSidebarRailButton(systemImage: destination.systemImage, title: destination.title, action: destination.action)
            button.accessibilityIdentifier = destination.identifier + "Rail"
            sidebarRailButtons[destination.identifier] = button
            buttons.append(button)
        }

        let stack = UIStackView(arrangedSubviews: buttons)
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 6
        rail.contentView.addSubview(stack)
        return rail
    }

    /// Kept above the expanded sidebar, in the same place, as in Safari.
    private func makeSidebarRailExpandButton() -> UIButton {
        let button = makeSidebarRailButton(systemImage: "arrow.up.left.and.arrow.down.right", title: "_sidebar_navigation_") { [weak self] in
            self?.toggleSidebarRail()
        }
        button.accessibilityIdentifier = "sidebarRailExpand"
        button.tag = Self.sidebarRailExpandTag
        if #available(iOS 26.0, *) {
            var configuration = UIButton.Configuration.glass()
            configuration.image = button.configuration?.image
            button.configuration = configuration
        } else {
            button.configuration?.background.backgroundColor = .tertiarySystemFill
            button.configuration?.background.cornerRadius = Self.sidebarRailButtonSize / 2
        }
        button.configuration?.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold)
        button.configuration?.baseForegroundColor = .label
        return button
    }

    private func makeSidebarRailButton(systemImage: String, title: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: systemImage)
        configuration.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: 20)
        configuration.background.cornerRadius = 12
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in action() })
        button.accessibilityLabel = NSLocalizedString(title, comment: "")
        button.largeContentTitle = button.accessibilityLabel
        button.showsLargeContentViewer = true
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Self.sidebarRailButtonSize),
            button.heightAnchor.constraint(equalToConstant: Self.sidebarRailButtonSize)
        ])
        return button
    }
}
