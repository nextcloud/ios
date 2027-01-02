// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit
import NextcloudKit

extension NCMainTabBarController {
    /// - Parameter interactive: the opening drag widens it out of the column; otherwise it widens by itself.
    func presentSidebar(interactive: Bool = false) {
        if sidebarHostingController != nil {
            NotificationCenter.default.post(name: NCSidebarView.closeRequested, object: self)
            return
        }
        guard presentedViewController == nil else { return }

        let growsFromRail = showsSidebarRail && sidebarDockedController == nil
        var sidebarView = makeSidebarView()
        if growsFromRail {
            sidebarView.narrowIntoRail = { [weak self] completion in
                guard let self else { return completion() }
                self.installSidebarRevealMask(width: self.sidebarRevealFullWidth)
                self.animateSidebarReveal(open: false, completion: completion)
            }
        }
        let hostingController = UIHostingController(rootView: sidebarView)
        hostingController.view.backgroundColor = .clear
        hostingController.view.accessibilityViewIsModal = true
        // Keep the overlay outside UITabBarController's child controllers.
        // SwiftUI handles the panel animation; UIKit only presents the transparent layer.
        hostingController.modalPresentationStyle = .overFullScreen
        sidebarHostingController = hostingController
        present(hostingController, animated: false)
        if growsFromRail {
            installSidebarRevealMask(width: sidebarRevealMinWidth)
            if !interactive {
                animateSidebarReveal(open: true)
            }
        }
    }

    // MARK: - Growing out of the column

    /// How much wider than the column the sidebar opens before its titles show.
    private static let sidebarRevealTitlesDistance: CGFloat = 24

    /// The column's width, with the window's margin: where the sidebar starts from and goes back to.
    private var sidebarRevealMinWidth: CGFloat {
        sidebarRailView?.bounds.width ?? Self.sidebarRailWidth
    }

    /// Where the sidebar over the content ends, as NCSidebarView lays it out.
    private var sidebarRevealFullWidth: CGFloat {
        let leadingInset = UIDevice.current.userInterfaceIdiom == .phone ? (view.window?.safeAreaInsets.left ?? 0) : view.safeAreaInsets.left
        return max(sidebarRevealMinWidth, min(320 + leadingInset, view.bounds.width - 56))
    }

    /// Masks the sidebar to `width`, and dims the content beside it as much as it has opened.
    /// A UIKit mask, so Core Animation runs it while SwiftUI builds the sidebar, and it also clips the glass buttons.
    private func installSidebarRevealMask(width: CGFloat) {
        guard let hostingView = sidebarHostingController?.view else { return }
        let mask = UIView(frame: CGRect(x: 0, y: 0, width: width, height: view.bounds.height))
        mask.backgroundColor = .black
        hostingView.mask = mask
        sidebarRevealMask = mask
        if sidebarRevealDimmingView == nil {
            // Over the content but under the presented sidebar, so its edge is where the dimming starts.
            let dimmingView = UIView(frame: view.bounds)
            dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            dimmingView.backgroundColor = .black
            dimmingView.isUserInteractionEnabled = false
            view.addSubview(dimmingView)
            sidebarRevealDimmingView = dimmingView
            // The sidebar's edge line, just beside its moving edge. Over the dimmed content rather than over
            // the sidebar's own background, where a light separator would be paler than the dimming next to it.
            let edgeView = UIView(frame: CGRect(x: 0, y: 0, width: 1 / max(1, view.traitCollection.displayScale), height: view.bounds.height))
            edgeView.backgroundColor = .separator
            edgeView.autoresizingMask = .flexibleHeight
            edgeView.isUserInteractionEnabled = false
            view.addSubview(edgeView)
            sidebarRevealEdgeView = edgeView
        }
        updateSidebarReveal(width: width)
    }

    private func updateSidebarReveal(width: CGFloat) {
        guard let mask = sidebarRevealMask else { return }
        let fullWidth = sidebarRevealFullWidth
        let minWidth = sidebarRevealMinWidth
        let width = min(max(width, minWidth), fullWidth)
        // The titles show only once it is clearly wider than the column, and go as it comes back.
        let threshold = minWidth + Self.sidebarRevealTitlesDistance
        if (mask.frame.width > threshold) != (width > threshold) {
            NotificationCenter.default.post(name: NCSidebarView.revealChanged, object: self, userInfo: ["beyondRail": width > threshold])
        }
        mask.frame.size.width = width
        sidebarRevealEdgeView?.frame.origin.x = width
        sidebarRevealDimmingView?.alpha = 0.25 * (width - minWidth) / max(1, fullWidth - minWidth)
    }

    /// Widens the sidebar to its own width, dropping the mask, or narrows it back into the column.
    private func animateSidebarReveal(open: Bool, completion: (() -> Void)? = nil) {
        // Same duration as the sidebar sliding in where there is no column (NCSidebarView), so both open alike.
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.3, delay: 0, options: [.curveEaseOut, .beginFromCurrentState]) {
            self.updateSidebarReveal(width: open ? self.sidebarRevealFullWidth : self.sidebarRevealMinWidth)
        } completion: { _ in
            if open {
                // Rotating later would leave a mask of the old size.
                self.sidebarHostingController?.view.mask = nil
                self.sidebarRevealMask = nil
            }
            completion?()
        }
    }

    /// Builds the overlay sidebar shared by all devices.
    func makeSidebarView(isDocked: Bool = false, isRail: Bool = false) -> NCSidebarView {
        NCSidebarView(account: account, controllerIdentifier: ObjectIdentifier(self), isDocked: isDocked, isRail: isRail, onClose: { [weak self] in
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
        }, openTeams: { [weak self] in
            self?.removeSidebar()
            self?.openSidebarTeams()
        }, openTeam: { [weak self] team in
            self?.removeSidebar()
            self?.openSidebarTeams(showing: team)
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
            self?.sidebarNavigationBarCenterY(in: (isRail ? self?.sidebarRailController : self?.sidebarHostingController ?? self?.sidebarDockedController)?.viewIfLoaded)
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
        case is UIHostingController<NCTeamsView>:
            return "sidebarTeams"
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
    /// Use public control types and accessibility traits, then the title, with the bar as fallback.
    private func sidebarNavigationBarCenterY(in hostingView: UIView?) -> CGFloat? {
        guard let navigationController = currentNavigationController(),
              !navigationController.isNavigationBarHidden else { return nil }
        let bar = navigationController.navigationBar
        guard let hostingView, let window = hostingView.window,
              bar.window === window, !bar.isHidden, !bar.bounds.isEmpty else { return nil }
        var frames = sidebarNavigationBarFrames(in: bar, navigationBar: bar) { view in
            view is UIControl && (view is UIButton || view.accessibilityTraits.contains(.button))
        }
        if frames.isEmpty {
            // A bar with no buttons, as Transfers has: its title sits on the same row,
            // which is higher than the middle of the bar.
            frames = sidebarNavigationBarFrames(in: bar, navigationBar: bar) { $0 is UILabel }
        }
        let centers = frames.map(\.midY).sorted()
        // The median avoids favoring either the leading or trailing button group.
        let barCenterY = centers.isEmpty ? bar.bounds.midY : centers[centers.count / 2]
        let safeTop = sidebarUsesExpandedPhonePortrait ? 0 : hostingView.safeAreaInsets.top
        let centerY = bar.convert(CGPoint(x: bar.bounds.midX, y: barCenterY), to: hostingView).y - safeTop

        return centerY
    }

    /// The frames, in the bar, of its visible views that `matches` accepts.
    private func sidebarNavigationBarFrames(in view: UIView, navigationBar: UINavigationBar, matches: (UIView) -> Bool) -> [CGRect] {
        guard !view.isHidden, view.alpha > 0 else { return [] }
        if matches(view) {
            let frame = view.convert(view.bounds, to: navigationBar)
            if !frame.isEmpty, navigationBar.bounds.contains(frame) {
                return [frame]
            }
        }
        return view.subviews.flatMap { subview in
            sidebarNavigationBarFrames(in: subview, navigationBar: navigationBar, matches: matches)
        }
    }

    private func removeSidebar() {
        guard let hostingController = sidebarHostingController else { return }
        hostingController.dismiss(animated: false)
        sidebarHostingController = nil
        sidebarRevealMask = nil
        sidebarRevealEdgeView?.removeFromSuperview()
        sidebarRevealEdgeView = nil
        sidebarRevealDimmingView?.removeFromSuperview()
        sidebarRevealDimmingView = nil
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
        browserController.account = account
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

    /// Opens the Teams list, pushing `team` unless it is an invitation, which is answered from the list.
    private func openSidebarTeams(showing team: NKTeam? = nil) {
        let model = NCTeamsModel(session: NCSession.shared.getSession(controller: self), sceneIdentifier: sceneIdentifier)

        let hostingController = UIHostingController(rootView: NCTeamsView(model: model))
        hostingController.title = NSLocalizedString("_teams_", comment: "")
        hostingController.navigationItem.largeTitleDisplayMode = .never

        hostingController.navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "plus"),
            primaryAction: UIAction { [weak model] _ in
                model?.isCreatingTeam = true
            }
        )
        hostingController.navigationItem.rightBarButtonItem?.accessibilityLabel = NSLocalizedString("_teams_create_", comment: "")

        let navigationController = NCTeamsNavigationController(rootViewController: hostingController)

        model.openTeam = { [weak navigationController] team in
            navigationController?.showTeam(team)
        }

        selectSidebarDestination(navigationController)

        if let team, !team.isInvitation {
            navigationController.showTeam(team, animated: false)
        }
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
        let translation = gesture.translation(in: view).x
        switch gesture.state {
        case .began:
            presentSidebar(interactive: true)
            updateSidebarReveal(width: sidebarRevealMinWidth + translation)
        case .changed:
            // Opening from the column, its edge follows the finger.
            updateSidebarReveal(width: sidebarRevealMinWidth + translation)
        case .ended, .cancelled, .failed:
            guard sidebarRevealMask != nil else { return }
            // A short drag goes back into the column; a long or quick one opens it.
            let opens = gesture.state == .ended
                && (translation > (sidebarRevealFullWidth - sidebarRevealMinWidth) / 3 || gesture.velocity(in: view).x > 500)
            animateSidebarReveal(open: opens) { [weak self] in
                if !opens {
                    self?.removeSidebar()
                }
            }
        default:
            break
        }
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
    private static let sidebarDockedWidth: CGFloat = 280
    /// The room the content keeps beside the expanded sidebar. With less (an iPad or a Duo in portrait),
    /// the system tab bar and the navigation bar no longer fit beside it.
    private static let sidebarDockedMinimumContentWidth: CGFloat = 600
    private static let sidebarRailButtonSize: CGFloat = 48
    private static let sidebarRailExpandTag = 0x5241494C
    private static let sidebarRailDividerTag = 0x5241494D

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
        updateTabBarMinimizeBehavior()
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
        var sidebarView = makeSidebarView(isDocked: true)
        sidebarView.startsNarrow = animated
        let hostingController = UIHostingController(rootView: sidebarView)
        // Measured against its own view, which stays while it narrows away after the controller lets it go.
        hostingController.rootView.navigationBarCenterY = { [weak self, weak hostingController] in
            self?.sidebarNavigationBarCenterY(in: hostingController?.viewIfLoaded)
        }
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
        // Like opening it by dragging: it widens out of the column, whose icons it shares, together with the content.
        if animated {
            let mask = UIView(frame: CGRect(x: 0, y: 0, width: sidebarRevealMinWidth, height: view.bounds.height))
            mask.backgroundColor = .black
            hostingController.view.mask = mask
        }
        animateSidebarRailChange(animated: animated) {
            hostingController.view.mask?.frame.size.width = hostingController.view.bounds.width
        } completion: {
            hostingController.view.mask = nil
        }
    }

    private func removeDockedSidebar() {
        guard let hostingController = sidebarDockedController else { return }
        sidebarDockedController = nil
        // It narrows back into the column: its titles go first.
        NotificationCenter.default.post(name: NCSidebarView.revealChanged, object: self, userInfo: ["beyondRail": false])
        let mask = UIView(frame: hostingController.view.bounds)
        mask.backgroundColor = .black
        hostingController.view.mask = mask
        let minWidth = sidebarRevealMinWidth
        animateSidebarRailChange {
            mask.frame.size.width = minWidth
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
        // The sidebar open over the content keeps its edge line beside it through a rotation.
        if sidebarRevealMask == nil {
            sidebarRevealEdgeView?.frame.origin.x = sidebarRevealFullWidth
        }
        guard showsSidebarRail, let rail = sidebarRailView,
              let expandButton = sidebarRailExpandButton else { return }
        // The column sits in the room the expanded sidebar's inset makes: measure from the window's own margin.
        var safe = view.safeAreaInsets
        safe.left -= additionalSafeAreaInsets.left
        rail.frame = CGRect(x: 0, y: 0, width: Self.sidebarRailWidth + safe.left, height: view.bounds.height)
        if let divider = rail.viewWithTag(Self.sidebarRailDividerTag) {
            // Kept above the column's content, which is added again when its margin changes.
            rail.bringSubviewToFront(divider)
            divider.frame = CGRect(x: rail.bounds.width - divider.bounds.width, y: 0, width: divider.bounds.width, height: rail.bounds.height)
        }
        // The sidebar inside is laid out as over the content, and clipped to the column.
        // Its icons never move: resized outside any rotation or expand animation, which would slide them away.
        if let railView = sidebarRailController?.view {
            UIView.performWithoutAnimation {
                railView.frame = view.bounds
                // UIKit can keep the margin the expanded sidebar gave it, as the column neither moves nor resizes
                // when it goes: adding it again makes it read the current one, or its icons stay out of sight.
                // The same goes for the top margin after a rotation, which would leave the settings button too low.
                if abs(railView.safeAreaInsets.left - view.safeAreaInsets.left) > 0.5
                    || abs(railView.safeAreaInsets.top - view.safeAreaInsets.top) > 0.5 {
                    railView.removeFromSuperview()
                    rail.addSubview(railView)
                }
                railView.layoutIfNeeded()
            }
        }
        if let dockedView = sidebarDockedController?.view {
            // Bounds and center, not frame: the view may be mid-slide with a transform.
            dockedView.bounds = CGRect(x: 0, y: 0, width: Self.sidebarDockedWidth + safe.left, height: view.bounds.height)
            dockedView.center = CGPoint(x: dockedView.bounds.midX, y: dockedView.bounds.midY)
        }
        let columnX = safe.left + (Self.sidebarRailWidth - Self.sidebarRailButtonSize) / 2
        expandButton.frame = CGRect(x: columnX, y: view.bounds.height - safe.bottom - Self.sidebarRailButtonSize - 12,
                                    width: Self.sidebarRailButtonSize, height: Self.sidebarRailButtonSize)
        // The sidebar keeps the navigation bar's height as last measured, and beside the content its own frame
        // never changes: whenever the layout does, the bar may have moved, so it measures again.
        updateSidebarRailSelection()
    }

    func updateSidebarRailSelection() {
        // The column is the sidebar itself: it follows the selection and the server's capabilities on its own.
        NotificationCenter.default.post(name: NCSidebarView.selectionChanged, object: self)
    }

    /// The column is the sidebar itself, clipped to the column's width: opened, its icons stay in place.
    private func makeSidebarRail() -> UIView {
        let rail = UIView()
        rail.clipsToBounds = true
        let hostingController = UIHostingController(rootView: makeSidebarView(isRail: true))
        hostingController.view.backgroundColor = .clear
        hostingController.safeAreaRegions = .container
        rail.addSubview(hostingController.view)
        sidebarRailController = hostingController
        // The sidebar's own edge falls beyond the column: draw the column's, as the sidebar shows it.
        let divider = UIView(frame: CGRect(x: -1, y: 0, width: 1 / max(1, view.traitCollection.displayScale), height: 0))
        divider.backgroundColor = .separator
        divider.autoresizingMask = [.flexibleLeftMargin, .flexibleHeight]
        divider.tag = Self.sidebarRailDividerTag
        rail.addSubview(divider)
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
