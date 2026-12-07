// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

@MainActor
@Observable
final class NCTeamDetailModel {
    var selectedTab: NCTeamDetailTab = .resources
    private(set) var resources: NCTeamLoadState<NKTeamResource> = .loading
    private(set) var members: NCTeamLoadState<NKTeamMember> = .loading

    @ObservationIgnored let team: NKTeam
    @ObservationIgnored let session: NCSession.Session
    @ObservationIgnored private let sceneIdentifier: String

    /// Invited, requesting or still at level 0: the team's content is not visible yet.
    var isPending: Bool {
        team.initiator?.isPending ?? true
    }

    var isManager: Bool {
        !isPending && team.initiator?.role.isManager == true
    }

    var settingsURL: URL? {
        isManager ? Self.absoluteURL(team.url, urlBase: session.urlBase) : nil
    }

    init(team: NKTeam, session: NCSession.Session, sceneIdentifier: String) {
        self.team = team
        self.session = session
        self.sceneIdentifier = sceneIdentifier
    }

    func load() async {
        async let resourcesLoaded: Void = loadResources()
        async let membersLoaded: Void = loadMembers()

        _ = await (resourcesLoaded, membersLoaded)
    }

    func loadResources() async {
        let result = await NextcloudKit.shared.getTeamResources(teamId: team.id, account: session.account)

        guard result.error == .success else {
            resources = .failed(NCTeamsError.loadTeam(result.error))
            return
        }

        resources = .loaded(Self.ordered(result.resources ?? []))
    }

    func loadMembers() async {
        let result = await NextcloudKit.shared.getTeamMembers(teamId: team.id, account: session.account)

        guard result.error == .success else {
            members = .failed(NCTeamsError.loadTeam(result.error))
            return
        }

        members = .loaded(NCTeamMemberList.ordered(result.members ?? []))
    }

    func retryResources() async {
        resources = .loading

        await loadResources()
    }

    func retryMembers() async {
        members = .loading

        await loadMembers()
    }

    func open(_ resource: NKTeamResource) {
        guard let url = Self.absoluteURL(resource.url, urlBase: session.urlBase) else { return }

        UIApplication.shared.open(url)
    }

    /// Team folders first, the rest in server order.
    nonisolated static func ordered(_ resources: [NKTeamResource]) -> [NKTeamResource] {
        resources.filter { $0.provider.kind == .teamFolder } + resources.filter { $0.provider.kind != .teamFolder }
    }

    /// Resolves a server link, which may be relative to the server address.
    nonisolated static func absoluteURL(_ link: String, urlBase: String) -> URL? {
        let link = link.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !link.isEmpty else { return nil }

        if let url = URL(string: link), url.scheme != nil {
            return url
        }

        let base = urlBase.hasSuffix("/") ? urlBase : urlBase + "/"

        return URL(string: link, relativeTo: URL(string: base))?.absoluteURL
    }
}
