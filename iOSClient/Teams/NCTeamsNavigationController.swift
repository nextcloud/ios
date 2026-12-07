// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

final class NCTeamsNavigationController: NCMainNavigationController {
    // Teams screens set their own bar items, which the shared option menu would clear.
    override func updateNavigationMenu() async {}
}
