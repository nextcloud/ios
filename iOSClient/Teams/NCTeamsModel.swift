// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import NextcloudKit

@MainActor
@Observable
final class NCTeamsModel {
    private(set) var state: NCTeamLoadState<NKTeam> = .loading
    var searchText = ""
    private(set) var respondingTeamIds: Set<String> = []
    var isCreatingTeam = false

    @ObservationIgnored let session: NCSession.Session
    @ObservationIgnored private let sceneIdentifier: String
    @ObservationIgnored var openTeam: (@MainActor (NKTeam) -> Void)?

    var visibleSections: NCTeamsSections {
        guard case .loaded(let teams) = state else { return NCTeamsSections(teams: []) }

        return NCTeamsSections(teams: teams).filtered(by: searchText)
    }

    private var windowScene: UIWindowScene? {
        SceneManager.shared.getWindowScene(controller: SceneManager.shared.getController(sceneIdentifier: sceneIdentifier))
    }

    init(session: NCSession.Session, sceneIdentifier: String) {
        self.session = session
        self.sceneIdentifier = sceneIdentifier
    }

    func load() async {
        let result = await NextcloudKit.shared.getTeams(account: session.account)

        guard result.error == .success else {
            state = .failed(NCTeamsError.loadTeams(result.error))
            return
        }

        state = .loaded(result.teams ?? [])
    }

    /// Returns the error message, or `nil` once the team exists and the list is reloaded.
    func createTeam(name: String) async -> String? {
        let result = await NextcloudKit.shared.createTeam(name: NCTeamName.trimmed(name), account: session.account)

        guard result.error == .success else {
            return NCTeamsError.createTeam(result.error)
        }

        await load()

        return nil
    }

    func respond(to team: NKTeam, accept: Bool) async {
        guard !respondingTeamIds.contains(team.id) else { return }

        respondingTeamIds.insert(team.id)

        let result = await NextcloudKit.shared.respondToTeamInvitation(teamId: team.id, accept: accept, account: session.account)

        if result.error == .success {
            await load()
        } else {
            await showErrorBanner(windowScene: windowScene, text: NCTeamsError.invitation(result.error, accept: accept))
        }

        respondingTeamIds.remove(team.id)
    }

    func retry() async {
        state = .loading

        await load()
    }
}
