// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum NCTeamAvatarSource: Hashable {
    case team(id: String)
    case user(id: String)
}
