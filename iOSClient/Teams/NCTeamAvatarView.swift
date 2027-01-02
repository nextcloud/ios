// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Milen Pivchev
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A round avatar showing the name's initials until the image loads.
struct NCTeamAvatarView: View {
    let source: NCTeamAvatarSource
    let displayName: String
    let session: NCSession.Session
    var size: CGFloat = 40

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image ?? NCUtility().createAvatar(displayName: displayName, size: size) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "person.crop.circle")
                    .resizable()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
        .task(id: source) {
            image = await NCTeamAvatarCache.shared.image(for: source, account: session.account, urlBase: session.urlBase)
        }
    }
}
