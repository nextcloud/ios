// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2018 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import StoreKit

class NCStoreReview: NSObject {
    let minimumRunCount = 5

    func getRunCounts() -> Int {
        return NCPreferences().appRunCount
    }

    func incrementAppRuns() {
        let preferences = NCPreferences()
        preferences.appRunCount += 1
    }

    func showStoreReview() {
        let runs = getRunCounts()

        if runs > minimumRunCount,
           let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            SKStoreReviewController.requestReview(in: windowScene)
        }
    }
}
