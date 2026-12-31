// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// The header a list shows when it has nothing: the look every empty screen of the app has,
/// see ``NCEmptyStateView``.
///
/// The list makes this header about half as tall as the screen, and the content sits at its bottom,
/// so it ends up around the middle of the screen while the list can still be pulled down to refresh.
class NCSectionFirstHeaderEmptyData: UICollectionReusableView {
    private let contentView = UIContentUnavailableView(configuration: .empty())

    override init(frame: CGRect) {
        super.init(frame: frame)
        setUp()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        contentView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(contentView)
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: bottomAnchor),
            contentView.topAnchor.constraint(greaterThanOrEqualTo: topAnchor)
        ])
    }

    /// - Parameters:
    ///   - systemImage: The name of an SF Symbol.
    ///   - title: What is missing, already localized.
    ///   - description: What to do about it, already localized.
    ///   - account: The account whose theme colours the symbol.
    func setContent(systemImage: String, title: String?, description: String? = nil, account: String?) {
        contentView.configuration = UIContentUnavailableConfiguration.emptyState(systemImage: systemImage, title: title, description: description, account: account)
    }
}
