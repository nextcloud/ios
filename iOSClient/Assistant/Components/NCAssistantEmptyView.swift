// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2024 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct NCAssistantEmptyView: View {
    @Environment(NCAssistantModel.self) var assistantModel
    let titleKey, subtitleKey: String

    var body: some View {
        NCEmptyStateView(NSLocalizedString(titleKey, comment: ""),
                         systemImage: "sparkles",
                         description: NSLocalizedString(subtitleKey, comment: ""),
                         account: assistantModel.controller?.account)
    }
}

#Preview {
    NCAssistantEmptyView(titleKey: "_no_tasks_", subtitleKey: "_create_task_subtitle_")
}
