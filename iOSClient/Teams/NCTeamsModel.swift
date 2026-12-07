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

    @ObservationIgnored let session: NCSession.Session
    @ObservationIgnored private let sceneIdentifier: String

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

    func retry() async {
        state = .loading

        await load()
    }
}
