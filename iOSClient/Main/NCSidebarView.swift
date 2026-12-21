// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

/// A glass overlay sidebar shared by iPad, iPhone and Duo.
@MainActor
struct NCSidebarView: View {
    static let selectionChanged = Notification.Name("NCSidebarSelectionChanged")
    static let closeRequested = Notification.Name("NCSidebarCloseRequested")
    /// Opening from the column: posted as it widens past the column or narrows back into it, with "beyondRail".
    static let revealChanged = Notification.Name("NCSidebarRevealChanged")
    private static let scrollTopID = "sidebarScrollTop"
    let account: String
    let controllerIdentifier: ObjectIdentifier
    /// Kept beside the content (the expanded column on a Duo opened flat) rather than over it:
    /// no backdrop, and choosing a destination leaves it open.
    var isDocked = false
    /// Set when it opens from the narrow column: UIKit widens it out of the column and narrows it back
    /// into it, calling the completion once it is narrow again.
    var narrowIntoRail: ((@escaping () -> Void) -> Void)?
    /// The narrow column itself: this same sidebar, clipped by UIKit to the column's width, with only
    /// the icons and the settings button showing. Opened, the sidebar's icons stay where the column's were.
    var isRail = false
    /// Expanded from the column with the button: its titles fade in as UIKit widens it.
    var startsNarrow = false
    let onClose: () -> Void
    let openSettings: () -> Void
    let openAssistant: () -> Void
    let openNotifications: () -> Void
    let openFiles: () -> Void
    let openPersonalFiles: () -> Void
    let openRecent: () -> Void
    let openShares: () -> Void
    let openGroupfolders: () -> Void
    let openTeams: () -> Void
    let openTeam: (NKTeam) -> Void
    let openTransfers: () -> Void
    let openOffline: () -> Void
    let openTrash: () -> Void
    let openAutoUpload: () -> Void
    let openScannedImages: () -> Void
    let openExternalSite: (String, String, Int) -> Void
    let openApp: (String, String?) -> Void
    var navigationBarCenterY: () -> CGFloat? = { nil }
    var usesExpandedPhonePortrait: () -> Bool = { false }
    var windowSafeAreaLeadingInset: () -> CGFloat = { 0 }
    var currentSelection: () -> String? = { nil }
    @State private var selectedDestination: String?
    @State private var headerHeight: CGFloat = 0
    @State private var navigationCenterY: CGFloat?
    /// Kept as state so a rotation re-applies the inset that `navigationBarCenterY` assumes.
    @State private var ignoresTopSafeArea = false
    @State private var updatedAccount: String?
    @State private var capabilitiesRevision = UUID()
    @State private var autoUploadCounter = NCAutoUploadCounter()
    /// Until read for this sidebar, the last subtitle and Auto Upload state read: a sidebar opened from the column
    /// starts with its rows as tall as they end up, instead of growing them a moment later.
    @State private var transfersSubtitle: String? = NCSidebarView.knownTransfersSubtitle
    private static var knownTransfersSubtitle: String?
    @State private var autoUploadEnabled: Bool?
    private static var knownAutoUploadEnabled: [String: Bool] = [:]
    @State private var quotaDescription = ""
    @State private var quotaProgress: Double = 0
    @State private var quotaHasLimit = false
    @State private var externalSites: [tableExternalSites] = []
    /// Read from the database for this sidebar; until then, the last ones read for the account.
    @State private var loadedCapabilities: NKCapabilities.Capabilities?
    /// The capabilities last read for each account: a new sidebar, such as the one opened from the column,
    /// starts with the rows the column shows, instead of adding Shares and Team folders a moment later.
    private static var knownCapabilities: [String: NKCapabilities.Capabilities] = [:]
    @State private var notificationCount: Int?
    @State private var savedTeams: [TableTeam] = []
    @State private var syncedTeams: [String: NKTeam] = [:]
    @State private var isSyncingTeams = false
    @State private var teamsCollapsed = NCPreferences().sidebarTeamsCollapsed
    @State private var isVisible = false
    @State private var isClosing = false
    /// Opening from the column: what the column does not show (titles, the rows below Transfers) shows
    /// once it is wider than the column, and goes again as it narrows back.
    @State private var showsBeyondRail = false
    /// Narrowing back into the column: the titles go first.
    @State private var hidesBeyondRail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    /// Invitations first, then a few of the user's teams; the rest are under All teams.
    private var sidebarTeams: ArraySlice<TableTeam> {
        savedTeams.prefix(5)
    }

    private var activeAccount: String {
        updatedAccount ?? account
    }

    private var capabilities: NKCapabilities.Capabilities? {
        loadedCapabilities ?? Self.knownCapabilities[activeAccount]
    }

    private var showsShares: Bool { capabilities?.fileSharingApiEnabled ?? false }
    private var showsGroupfolders: Bool { capabilities?.groupfoldersEnabled ?? false }
    private var showsAssistant: Bool { capabilities?.assistantEnabled ?? false }
    private var showsNotifications: Bool { !(capabilities?.notification.isEmpty ?? true) }

    /// Beside the column, or the column itself: the icons sit in the column's lane, so they do not move as it widens.
    private var alignsWithRail: Bool {
        isDocked || isRail || narrowIntoRail != nil
    }

    /// Stays on screen beside the content rather than over it.
    private var isPinned: Bool {
        isDocked || isRail
    }

    /// How much of what the column leaves out shows: none in the column, fading in as it opens from it.
    private var beyondRailOpacity: Double {
        if isRail || hidesBeyondRail { return 0 }
        return narrowIntoRail == nil && !startsNarrow || showsBeyondRail ? 1 : 0
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Color.clear
                // The docked sidebar is there from the first frame: UIKit slides it in.
                // Opening from the column, it does not slide: UIKit reveals it from the column's width.
                if isVisible || isPinned {
                    sidebarPanel(geometry: geometry)
                        .transition(narrowIntoRail == nil ? .move(edge: .leading) : .identity)
                }
            }
        }
        .task {
            // The docked sidebar is slid in by UIKit together with the content.
            if isPinned {
                updateHeaderLayout()
                if startsNarrow {
                    withAnimation(reduceMotion ? nil : .easeIn(duration: 0.25)) {
                        showsBeyondRail = true
                    }
                }
                return
            }
            // Present the overlay before inserting the panel with its slide transition.
            if !reduceMotion, narrowIntoRail == nil {
                do {
                    try await Task.sleep(for: .milliseconds(50))
                } catch {
                    return
                }
            }
            guard !isClosing, !Task.isCancelled else { return }
            updateHeaderLayout()
            // From the column UIKit already reveals it: animating here too would make its glass buttons flash in.
            withAnimation(reduceMotion || narrowIntoRail != nil ? nil : .easeOut(duration: 0.3)) {
                isVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.revealChanged)
            .receive(on: DispatchQueue.main)) { notification in
            guard narrowIntoRail != nil || isDocked,
                  let controller = notification.object as? NCMainTabBarController,
                  ObjectIdentifier(controller) == controllerIdentifier,
                  let beyondRail = notification.userInfo?["beyondRail"] as? Bool else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                showsBeyondRail = beyondRail
                hidesBeyondRail = !beyondRail
            }
        }
        // Only the expanded phone portrait layout (Duo) inherits the navbar inset.
        // Other phones and iPad retain their original safe-area behavior.
        .ignoresSafeArea(.container, edges: ignoresTopSafeArea ? .top : [])
        .onGeometryChange(for: CGRect.self) { geometry in
            geometry.frame(in: .global)
        } action: { _ in
            updateHeaderLayout()
        }
        .background {
            // Only the backdrop extends beyond the safe area, not the panel's controls.
            // Opening from the column, UIKit dims the content right up to the sidebar's moving edge.
            Color.black.opacity(isVisible && !isDocked && narrowIntoRail == nil ? 0.25 : 0)
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .allowsHitTesting(!isPinned)
                .onTapGesture { close(then: onClose) }
                .accessibilityHidden(true)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    // Ignore vertical scrolling and short accidental movements.
                    let translation = value.translation
                    guard !isPinned, translation.width < 0,
                          abs(translation.width) > abs(translation.height) * 1.5,
                          translation.width < -60 || value.predictedEndTranslation.width < -100 else { return }
                    close(then: onClose)
                }
        )
        .onReceive(NotificationCenter.default.publisher(for: Self.selectionChanged)
            .receive(on: DispatchQueue.main)) { notification in
            guard let controller = notification.object as? NCMainTabBarController,
                  ObjectIdentifier(controller) == controllerIdentifier else { return }
            // The column stays on screen while the navigation bar changes: its header follows it too.
            updateHeaderLayout()
        }
        .onReceive(NotificationCenter.default.publisher(for: Self.closeRequested)
            .receive(on: DispatchQueue.main)) { notification in
            guard let controller = notification.object as? NCMainTabBarController,
                  ObjectIdentifier(controller) == controllerIdentifier,
                  // The request is meant for the sidebar over the content, not the one beside it.
                  !isPinned else { return }
            close(then: onClose)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name(NCGlobal.shared.notificationCenterChangeUser))
            .receive(on: DispatchQueue.main)) { notification in
            guard let controller = notification.userInfo?["controller"] as? NCMainTabBarController,
                  ObjectIdentifier(controller) == controllerIdentifier,
                  let account = notification.userInfo?["account"] as? String,
                  account == controller.account else { return }

            // Hide the previous account's actions while loading the new cached capabilities.
            updatedAccount = account
            externalSites = []
            savedTeams = []
            syncedTeams = [:]
            autoUploadEnabled = nil
            autoUploadCounter.stop(reset: true)
            quotaDescription = ""
            quotaProgress = 0
            quotaHasLimit = false
            loadedCapabilities = nil
            notificationCount = nil
            capabilitiesRevision = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name(NCGlobal.shared.notificationCenterServerDidUpdate))
            .receive(on: DispatchQueue.main)) { notification in
            guard let account = notification.userInfo?["account"] as? String,
                  account == activeAccount else { return }
            capabilitiesRevision = UUID()
        }
        .task(id: activeAccount) {
            let account = activeAccount
            autoUploadEnabled = nil
            autoUploadCounter.stop(reset: true)
            defer { autoUploadCounter.stop() }
            // Keep sidebar counters current only while the overlay is visible.
            while !Task.isCancelled {
                let tableAccount = await NCManageDatabase.shared.getTableAccountAsync(account: account)
                guard !Task.isCancelled else { return }
                if let tableAccount, autoUploadEnabled != tableAccount.autoUploadStart {
                    autoUploadCounter.stop(reset: true)
                    autoUploadEnabled = tableAccount.autoUploadStart
                    Self.knownAutoUploadEnabled[account] = tableAccount.autoUploadStart
                    autoUploadCounter.start(account: account,
                                            urlBase: tableAccount.urlBase,
                                            userId: tableAccount.userId,
                                            autoUploadStart: tableAccount.autoUploadStart)
                }
                await updateTransfersSubtitle()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        .task(id: "\(activeAccount)-\(capabilitiesRevision)") {
            // The column doesn't show the teams.
            guard !isRail else { return }

            let account = activeAccount
            savedTeams = await NCManageDatabase.shared.getTeamsAsync(account: account)

            guard !Task.isCancelled else { return }

            isSyncingTeams = true

            let result = await NextcloudKit.shared.getTeams(account: account)

            guard !Task.isCancelled else { return }

            isSyncingTeams = false

            // Not found means Teams is gone from the server, so saved teams go too; other failures keep them.
            guard result.error == .success || result.error.kind == .notFound else { return }

            let sections = NCTeamsSections(teams: result.teams ?? [])
            let teams = sections.invitations + sections.myTeams

            await NCManageDatabase.shared.setTeamsAsync(account: account, teams: teams)
            let saved = await NCManageDatabase.shared.getTeamsAsync(account: account)

            guard !Task.isCancelled else { return }

            savedTeams = saved
            syncedTeams = Dictionary(teams.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        .task(id: "\(activeAccount)-\(capabilitiesRevision)") {
            // Account changes and server updates cancel the previous read automatically.
            let capabilities = await NCManageDatabase.shared.getCapabilities(account: activeAccount)
            let tableAccount = await NCManageDatabase.shared.getTableAccountAsync(account: activeAccount)
            guard !Task.isCancelled else { return }
            if !NCBrandOptions.shared.disable_more_external_site, capabilities?.externalSites == true {
                externalSites = (NCManageDatabase.shared.getAllExternalSites(account: activeAccount) ?? [])
                    .filter { !$0.name.isEmpty && !$0.url.isEmpty }
            } else {
                externalSites = []
            }
            loadedCapabilities = capabilities
            Self.knownCapabilities[activeAccount] = capabilities
            if let tableAccount {
                updateQuota(tableAccount)
            } else {
                quotaDescription = ""
            }
            if showsNotifications {
                let notificationAccount = activeAccount
                let results = await NextcloudKit.shared.getNotificationsAsync(account: notificationAccount)
                guard !Task.isCancelled, activeAccount == notificationAccount,
                      results.error == .success, let notifications = results.notifications else { return }
                notificationCount = notifications.count
            } else {
                notificationCount = nil
            }
        }
    }

    private func sidebarPanel(geometry: GeometryProxy) -> some View {
        // Measure against the stationary container, not the sliding panel.
        Group {
            // Keep the content clear of the landscape camera area, while glass reaches the edge.
            let leadingInset = contentLeadingInset(geometry: geometry)
            // Preserve the content width and a visible strip of the underlying screen.
            let width = isDocked ? geometry.size.width : max(0, min(320 + leadingInset, geometry.size.width - 56))
            ZStack(alignment: .leading) {
                VStack {
                    sidebarHeader
                        .onGeometryChange(for: CGFloat.self) { geometry in
                            geometry.size.height
                        } action: { height in
                            headerHeight = height
                            updateNavigationLayout()
                        }
                        .padding(.leading, headerLeadingInset(geometry: geometry))
                        // Docked, the settings button sits in the column of the expand button below it,
                        // centered 32 points from the edge like the column's icons.
                        .padding(.leading, alignsWithRail ? 9 : 16)
                        .padding(.trailing, 16)
                        .padding(.top, headerTopInset)
                        .padding(.bottom, 16)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ScrollViewReader { proxy in
                                // Narrowing back into the column, which never scrolls: back at the top, its icons
                                // reach the column's places instead of jumping there at the end.
                                Color.clear
                                    .frame(height: 0)
                                    .id(Self.scrollTopID)
                                    .onChange(of: hidesBeyondRail) { _, hides in
                                        guard hides, isDocked else { return }
                                        // Quicker than the narrowing, which starts a moment before it, so it is at the top first.
                                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                            proxy.scrollTo(Self.scrollTopID, anchor: .top)
                                        }
                                    }
                            }
                            sectionTitle("_home_")
                            sidebarItem("_all_files_", systemImage: "folder", isSelected: selectedDestination == "sidebarFiles", action: openFiles)
                                .accessibilityIdentifier("sidebarFiles")
                            sidebarItem("_personal_files_", systemImage: "person", isSelected: selectedDestination == "sidebarPersonalFiles", action: openPersonalFiles)
                                .accessibilityIdentifier("sidebarPersonalFiles")
                            sidebarItem("_recent_", systemImage: "clock.arrow.circlepath", isSelected: selectedDestination == "sidebarRecent", action: openRecent)
                                .accessibilityIdentifier("sidebarRecent")
                            if showsShares {
                                sidebarItem("_list_shares_", systemImage: "person.badge.plus", isSelected: selectedDestination == "sidebarShares", action: openShares)
                                    .accessibilityIdentifier("sidebarShares")
                            }
                            if showsGroupfolders {
                                sidebarItem("_group_folders_", systemImage: "folder.badge.person.crop", isSelected: selectedDestination == "sidebarGroupfolders", action: openGroupfolders)
                                    .accessibilityIdentifier("sidebarGroupfolders")
                            }
                            sidebarItem("_offline_files_", systemImage: "arrow.down.circle.dotted", isSelected: selectedDestination == "sidebarOffline", action: openOffline)
                                .accessibilityIdentifier("sidebarOffline")
                            sidebarItem("_trash_view_", systemImage: "trash", isSelected: selectedDestination == "sidebarTrash", action: openTrash)
                                .accessibilityIdentifier("sidebarTrash")
                            sectionTitle("_status_", top: 20)
                            sidebarItem("_transfers_", systemImage: "arrow.left.arrow.right", isSelected: selectedDestination == "sidebarTransfers", subtitle: transfersSubtitle, action: openTransfers)
                                .accessibilityIdentifier("sidebarTransfers")
                            // Not in the column: they fade in as the sidebar opens from it.
                            Group {
                                teamsHeader
                                if !teamsCollapsed {
                                    ForEach(sidebarTeams, id: \.id) { saved in
                                        // A saved team opens only once the server confirms it.
                                        let team = syncedTeams[saved.id]

                                        sidebarItem(Text(verbatim: saved.displayName),
                                                    icon: NCTeamAvatarView(source: .team(id: saved.id),
                                                                           displayName: saved.displayName,
                                                                           session: NCSession.shared.getSession(account: activeAccount),
                                                                           size: 28),
                                                    subtitle: saved.isInvitation ? NSLocalizedString("_teams_invited_", comment: "") : nil) {
                                            if let team {
                                                openTeam(team)
                                            }
                                        }
                                        .disabled(team == nil)
                                        .opacity(team == nil ? 0.4 : 1)
                                        .accessibilityIdentifier("sidebarTeam-\(saved.id)")
                                    }
                                    sidebarItem(Text("_teams_all_"),
                                                icon: Image(systemName: "person.3").resizable().scaledToFit().frame(width: 28),
                                                isSelected: selectedDestination == "sidebarTeams",
                                                showsDisclosure: true,
                                                action: openTeams)
                                        .accessibilityIdentifier("sidebarTeams")
                                }
                                sectionTitle("_media_", top: 20)
                                sidebarItem(Text("_auto_upload_folder_"), icon: autoUploadIcon, subtitle: autoUploadSubtitle, action: openAutoUpload)
                                    .accessibilityIdentifier("sidebarAutoUpload")
                                sidebarItem("_scanned_images_", systemImage: "doc.text.viewfinder", isSelected: false, action: openScannedImages)
                                    .accessibilityIdentifier("sidebarScannedImages")
                                if !externalSites.isEmpty {
                                    sectionTitle("_external_sites_", top: 20)
                                    ForEach(externalSites, id: \.idExternalSite) { site in
                                        sidebarItem(LocalizedStringKey(site.name),
                                                    systemImage: site.type == "settings" ? "gear" : "network",
                                                    isSelected: selectedDestination == "sidebarExternalSite-\(site.idExternalSite)") {
                                            openExternalSite(site.url, site.name, site.idExternalSite)
                                        }
                                        .accessibilityIdentifier("sidebarExternalSite-\(site.idExternalSite)")
                                    }
                                }
                                if !NCBrandOptions.shared.disable_show_more_nextcloud_apps_in_settings {
                                    sectionTitle("_apps_", top: 20)
                                    sidebarApp("Talk", image: "talk-template") {
                                        openApp(NCGlobal.shared.talkSchemeUrl, NCGlobal.shared.talkAppStoreUrl)
                                    }
                                    .accessibilityIdentifier("sidebarTalk")
                                    sidebarApp("Notes", image: "notes-template") {
                                        openApp(NCGlobal.shared.notesSchemeUrl, NCGlobal.shared.notesAppStoreUrl)
                                    }
                                    .accessibilityIdentifier("sidebarNotes")
                                    sidebarApp("_more_apps_", image: "more-apps-template") {
                                        openApp(NCGlobal.shared.moreAppsUrl, nil)
                                    }
                                    .accessibilityIdentifier("sidebarMoreApps")
                                }
                            }
                            .opacity(beyondRailOpacity)
                            .allowsHitTesting(!isRail)
                            .accessibilityHidden(isRail)
                        }
                        // Let the final row scroll completely above the fade.
                        .padding(.bottom, quotaDescription.isEmpty ? 0 : 32)
                    }
                    // Its icons all fit, and what is below them is not shown in the column: scrolled, they would
                    // no longer sit where the sidebar opened from it puts them.
                    .scrollDisabled(isRail)
                    .mask {
                        VStack(spacing: 0) {
                            Rectangle()
                            if !quotaDescription.isEmpty {
                                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                    .frame(height: 32)
                            }
                        }
                    }
                    quotaFooter
                        .opacity(beyondRailOpacity)
                        .accessibilityHidden(isRail)
                        // Leave room for the column's expand button, which stays at the bottom.
                        .padding(.bottom, isDocked ? 84 : 0)
                }
                .padding(.leading, leadingInset)
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background {
                    // Extend only the glass beneath the landscape camera margin.
                    // Controls keep their safe-area positioning and navbar alignment.
                    sidebarBackground
                        .ignoresSafeArea(.container)
                }
                .accessibilityAddTraits(isPinned ? [] : .isModal)
                .accessibilityAction(.escape) { close(then: onClose) }
            }
        }
    }

    private func updateTransfersSubtitle() async {
        let database = NCManageDatabase.shared
        async let progress = database.getMetadatasStatusCountAsync(status: TransfersFilter.progress.statuses)
        async let waiting = database.getMetadatasStatusCountAsync(status: TransfersFilter.waiting.statuses)
        async let errors = database.getMetadatasStatusCountAsync(status: TransfersFilter.error.statuses)
        let counts = await (progress, waiting, errors)
        guard !Task.isCancelled else { return }
        let states = [("_in_error_", counts.2), ("_in_progress_", counts.0), ("_in_waiting_", counts.1)]
        let subtitle: String
        if let state = states.first(where: { $0.1 > 0 }) {
            subtitle = "\(state.1) \(NSLocalizedString(state.0, comment: ""))"
        } else {
            subtitle = NSLocalizedString("_no_transfer_in_progress_", comment: "")
        }
        Self.knownTransfersSubtitle = subtitle
        if transfersSubtitle != subtitle { transfersSubtitle = subtitle }
    }

    private var autoUploadIcon: some View {
        NCFocusedAutoUploadCloudAnimation(
            size: 36,
            cloudColor: Color(NCBrandColor.shared.iconImageColor),
            arrowColor: autoUploadIsEnabled == true && !reduceMotion ? Color(UIColor.systemBackground) : Color(NCBrandColor.shared.iconImageColor),
            isAnimated: autoUploadIsEnabled == true && !reduceMotion
        )
    }

    private var autoUploadIsEnabled: Bool? {
        autoUploadEnabled ?? Self.knownAutoUploadEnabled[activeAccount]
    }

    private var autoUploadSubtitle: String? {
        guard let autoUploadEnabled = autoUploadIsEnabled else { return nil }
        guard autoUploadEnabled else { return NSLocalizedString("_disabled_", comment: "") }
        if autoUploadCounter.isLoaded,
           autoUploadCounter.count > 0 || autoUploadCounter.failedCount > 0 || autoUploadCounter.isSuspended {
            // The Auto Upload screen has its own progress row; here the percentage follows the queue.
            // Not next to the error of a suspended queue, which is not making progress.
            guard !autoUploadCounter.isSuspended, let percentage = autoUploadCounter.assetProgressPercentage else {
                return autoUploadCounter.itemsLeftSummary
            }
            return autoUploadCounter.itemsLeftSummary + " · " + percentage
        }
        return NSLocalizedString("_active_", comment: "")
    }

    private func updateQuota(_ tableAccount: tableAccount) {
        let utility = NCUtilityFileSystem()
        let total: String
        switch tableAccount.quotaTotal {
        case -1:
            total = "0"
        case -2:
            total = NSLocalizedString("_quota_space_unknown_", comment: "")
        case -3:
            total = NSLocalizedString("_quota_space_unlimited_", comment: "")
        default:
            total = utility.transformedSize(tableAccount.quotaTotal)
        }
        quotaDescription = String.localizedStringWithFormat(
            NSLocalizedString("_quota_using_", comment: ""),
            utility.transformedSize(tableAccount.quotaUsed),
            total
        )
        quotaHasLimit = tableAccount.quotaTotal > 0
        quotaProgress = min(max(tableAccount.quotaRelative / 100, 0), 1)
    }

    /// A noninteractive footer, separate from the scrollable navigation destinations.
    @ViewBuilder
    private var quotaFooter: some View {
        if !quotaDescription.isEmpty {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .stroke(Color.secondary, lineWidth: 1.5)
                    if quotaHasLimit && quotaProgress > 0 {
                        Path { path in
                            let center = CGPoint(x: 14, y: 14)
                            path.move(to: center)
                            path.addArc(center: center, radius: 13,
                                        startAngle: .degrees(-90),
                                        endAngle: .degrees(-90 + 360 * quotaProgress),
                                        clockwise: false)
                            path.closeSubpath()
                        }
                        .fill(quotaProgress >= 0.9 ? Color.red : Color.secondary)
                    }
                }
                .frame(width: 28, height: 28)
                .accessibilityHidden(true)
                Text(quotaDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 44)
            .padding(.trailing, 32)
            .padding(.top, 12)
            .padding(.bottom, 16)
            .accessibilityElement(children: .combine)
        }
    }

    private var headerTopInset: CGFloat {
        // Align centers when the navigation bar is beside the panel. When its
        // center is above the overlay, give the separate header normal breathing room.
        guard let navigationCenterY else { return 0 }
        if navigationCenterY < 0 {
            return 16
        }
        return max(0, navigationCenterY - headerHeight / 2)
    }

    private func updateHeaderLayout() {
        selectedDestination = currentSelection()
        updateNavigationLayout()
    }

    /// Reads the layout and the bar position together: the measurement assumes the top inset of the same layout.
    private func updateNavigationLayout() {
        ignoresTopSafeArea = usesExpandedPhonePortrait()
        navigationCenterY = navigationBarCenterY()
    }

    private func contentLeadingInset(geometry: GeometryProxy) -> CGFloat {
        // The docked sidebar's view already starts at the screen edge with the window's safe area,
        // and its position changes while it slides: measuring it would push the rows aside.
        guard UIDevice.current.userInterfaceIdiom == .phone, !isDocked else { return 0 }
        // Subtract the safe margin SwiftUI already applied to avoid counting it twice.
        return max(0, windowSafeAreaLeadingInset() - geometry.frame(in: .global).minX)
    }

    private func headerLeadingInset(geometry: GeometryProxy) -> CGFloat {
        // Beside the column, the settings button stays where the column shows it.
        guard UIDevice.current.userInterfaceIdiom == .pad, !alignsWithRail else { return 0 }
        if #available(iOS 26.0, *) {
            // Keep the custom header clear of system UI occupying the window's leading corner.
            return geometry.containerCornerInsets.topLeading.width
        }
        return 0
    }

    @ViewBuilder
    private var sidebarBackground: some View {
        if alignsWithRail {
            // Beside the content there is nothing to show through: glass only renders differently while
            // the sidebar widens and narrows, which flickers on a dark background.
            // Without the glass and its edge, a hairline tells the sidebar from the content, as the column's does.
            Color(uiColor: .systemBackground)
                .overlay(alignment: .trailing) {
                    // Opened from the column, UIKit draws the line beside its moving edge.
                    if narrowIntoRail == nil {
                        Color(uiColor: .separator).frame(width: 1 / displayScale)
                    }
                }
        } else if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(.regular, in: Rectangle())
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    @ViewBuilder
    private var sidebarHeader: some View {
        if #available(iOS 26.0, *) {
            headerButtons.buttonStyle(.glass)
        } else {
            headerButtons.buttonStyle(.bordered)
        }
    }

    private var headerButtons: some View {
        HStack {
            headerButton("_settings_", systemImage: "gearshape", action: openSettings)
                .accessibilityIdentifier("sidebarSettings")

            Spacer()

            // The column shows only the settings button, in the same place.
            if showsAssistant, !isRail {
                headerButton("_assistant_", systemImage: "sparkles", action: openAssistant)
                    .accessibilityIdentifier("sidebarAssistant")
            }

            if showsNotifications, !isRail {
                headerButton("_notifications_", systemImage: "bell.fill", action: openNotifications)
                    .overlay(alignment: .topTrailing) {
                        if let notificationCount, notificationCount > 0 {
                            Text(notificationCount > 99 ? "99+" : String(notificationCount))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(.red, in: Capsule())
                                .offset(notificationBadgeOffset)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityValue(notificationCount.map { String($0) } ?? "")
                    .accessibilityIdentifier("sidebarNotifications")
            }
        }
        .buttonBorderShape(.circle)
        .controlSize(.regular)
    }

    private var notificationBadgeOffset: CGSize {
        if #available(iOS 26.0, *) {
            return CGSize(width: 6, height: -6)
        }
        // The bordered header can sit at the safe-area edge; keep its badge within the measured row.
        return .zero
    }

    /// A section's title; the column shows a short line in its place.
    private func sectionTitle(_ title: LocalizedStringKey, top: CGFloat = 0) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .opacity(beyondRailOpacity)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .leading) {
                if alignsWithRail {
                    Capsule()
                        .fill(Color.secondary.opacity(0.4))
                        .frame(width: 24, height: 2)
                        .opacity(1 - beyondRailOpacity)
                        .accessibilityHidden(true)
                }
            }
            .padding(.leading, alignsWithRail ? 20 : 32)
            .padding(.trailing, 32)
            .padding(.top, top)
            .padding(.bottom, 8)
            .accessibilityHidden(isRail)
    }

    /// The Teams section's title, which folds the section away.
    private var teamsHeader: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy) {
                teamsCollapsed.toggle()
            }

            NCPreferences().sidebarTeamsCollapsed = teamsCollapsed
        } label: {
            HStack {
                Text("_teams_")
                Spacer()
                if isSyncingTeams {
                    ProgressView()
                        .controlSize(.mini)
                }
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(teamsCollapsed ? -90 : 0))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, alignsWithRail ? 20 : 32)
        .padding(.trailing, 32)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .accessibilityLabel(String(format: NSLocalizedString(teamsCollapsed ? "_share_expand_folder_" : "_share_collapse_folder_", comment: ""),
                                   NSLocalizedString("_teams_", comment: "")))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("sidebarTeamsHeader")
    }

    /// A fixed icon column keeps every destination's title aligned.
    private func sidebarItem(_ title: LocalizedStringKey, systemImage: String, isSelected: Bool, subtitle: String? = nil, action: @escaping () -> Void) -> some View {
        sidebarItem(Text(title), icon: Image(systemName: systemImage).font(.system(size: 20, weight: .regular)), isSelected: isSelected, subtitle: subtitle, action: action)
    }

    private func sidebarApp(_ title: LocalizedStringKey, image: String, action: @escaping () -> Void) -> some View {
        sidebarItem(Text(title), icon: Image(image).resizable().scaledToFit().frame(width: 20, height: 20), action: action)
    }

    private func sidebarItem<Icon: View>(_ title: Text, icon: Icon, isSelected: Bool = false, subtitle: String? = nil, showsDisclosure: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            // The docked sidebar and the column stay beside the content while it changes.
            if isPinned {
                action()
            } else {
                close(then: action)
            }
        } label: {
            HStack(spacing: 12) {
                icon.frame(width: 28, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    title
                        .font(.callout)
                        .fontWeight(isSelected ? .semibold : .regular)
                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // The column keeps the titles' room, so its rows are as tall as the sidebar's;
                // opening from it, they fade in rather than showing a sliver inside it.
                .opacity(beyondRailOpacity)
                if showsDisclosure {
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Beside the column, the icon centers in its lane, 32 points from the edge.
            .padding(.leading, alignsWithRail ? 10 : 16)
            .padding(.trailing, 16)
            .padding(.vertical, 8)
            .background(alignment: .leading) {
                if isSelected {
                    // As narrow as the column, it surrounds the icon alone; it widens with the titles.
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: alignsWithRail && beyondRailOpacity == 0 ? 48 : nil)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, alignsWithRail ? 8 : 28)
        .padding(.trailing, 16)
        // Spelled out, since the column keeps the titles transparent.
        .accessibilityLabel(title)
        .accessibilityValue(subtitle ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func headerButton(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            if isPinned {
                action()
            } else {
                close(then: action)
            }
        } label: {
            Label(title, systemImage: systemImage)
                .labelStyle(.iconOnly)
                .font(.title2)
                .frame(width: 32, height: 32)
        }
    }

    private func close(then action: @escaping () -> Void) {
        if isRail {
            action()
            return
        }
        guard !isClosing else { return }
        isClosing = true
        if let narrowIntoRail {
            narrowIntoRail(action)
            return
        }
        withAnimation(reduceMotion ? nil : .easeIn(duration: 0.3), completionCriteria: .removed) {
            isVisible = false
        } completion: {
            action()
        }
    }
}
