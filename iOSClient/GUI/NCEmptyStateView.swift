// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// The one look of a screen that has nothing to show: the system's content-unavailable view, with its
/// symbol in the colour of the account's theme.
///
/// Every empty screen uses this view, or ``UIKit/UIContentUnavailableConfiguration/emptyState(systemImage:title:description:account:)``
/// in UIKit, so that sizes, fonts, spacing and colour are decided in one place. Do not build an empty
/// screen by hand, and do not set fonts or colours on this one.
struct NCEmptyStateView<Actions: View>: View {
    private let title: String
    private let systemImage: String
    private let description: String?
    private let account: String?
    private let actions: Actions

    /// - Parameters:
    ///   - title: What is missing, already localized.
    ///   - systemImage: The name of an SF Symbol.
    ///   - description: What to do about it, already localized.
    ///   - account: The account whose theme colours the symbol.
    ///   - actions: Buttons shown under the text, for example to create the first item.
    init(_ title: String, systemImage: String, description: String? = nil, account: String?, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.account = account
        self.actions = actions()
    }

    var body: some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image(systemName: systemImage)
                    .foregroundStyle(Color(NCBrandColor.shared.getElement(account: account)))
            }
        } description: {
            if let description, !description.isEmpty {
                Text(description)
            }
        } actions: {
            actions
        }
    }
}

extension NCEmptyStateView where Actions == EmptyView {
    init(_ title: String, systemImage: String, description: String? = nil, account: String?) {
        self.init(title, systemImage: systemImage, description: description, account: account) { EmptyView() }
    }
}

extension UIContentUnavailableConfiguration {
    /// The look of ``NCEmptyStateView`` for a UIKit screen.
    static func emptyState(systemImage: String, title: String?, description: String? = nil, account: String?) -> UIContentUnavailableConfiguration {
        var configuration = UIContentUnavailableConfiguration.empty()
        configuration.image = UIImage(systemName: systemImage)
        configuration.imageProperties.tintColor = NCBrandColor.shared.getElement(account: account)
        configuration.text = title
        configuration.secondaryText = description
        return configuration
    }
}
