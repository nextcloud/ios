// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import SwiftUI
import NextcloudKit

final class NCTeamsNavigationController: NCMainNavigationController {
    // Teams screens set their own bar items, which the shared option menu would clear.
    override func updateNavigationMenu() async {}

    func showTeam(_ team: NKTeam, animated: Bool = true) {
        guard let controller else { return }

        let model = NCTeamDetailModel(team: team, session: session, sceneIdentifier: controller.sceneIdentifier)

        let hostingController = UIHostingController(rootView: NCTeamDetailView(model: model))
        hostingController.title = team.displayName
        hostingController.navigationItem.largeTitleDisplayMode = .never

        if let settingsURL = model.settingsURL {
            let settingsItem = UIBarButtonItem(image: UIImage(systemName: "gearshape"), primaryAction: UIAction { _ in
                UIApplication.shared.open(settingsURL)
            })

            settingsItem.accessibilityLabel = NSLocalizedString("_team_settings_", comment: "")
            hostingController.navigationItem.rightBarButtonItem = settingsItem
        }

        pushViewController(hostingController, animated: animated)
    }
}
