// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Testing
@testable import Nextcloud

@Suite("Preferences kept outside NCPreferences move into it")
struct NCPreferencesMigrationTests {
    /// Two throwaway domains, so the tests never touch the app's real preferences.
    private func makeDefaults() -> (legacy: UserDefaults, preferences: UserDefaults) {
        let suffix = UUID().uuidString
        let legacyName = "NCPreferencesMigrationTests.legacy.\(suffix)"
        let preferencesName = "NCPreferencesMigrationTests.preferences.\(suffix)"
        let legacy = UserDefaults(suiteName: legacyName)!
        let preferences = UserDefaults(suiteName: preferencesName)!
        legacy.removePersistentDomain(forName: legacyName)
        preferences.removePersistentDomain(forName: preferencesName)
        return (legacy, preferences)
    }

    @Test("Each legacy value moves to its preference key and leaves the old key")
    func movesLegacyValues() {
        let (legacy, preferences) = makeDefaults()
        let covers = ["folder": ["cover", "42"]]
        legacy.set(true, forKey: "locationExplanationShown")
        legacy.set(covers, forKey: "photoFolderCovers")
        legacy.set(7, forKey: "numberOfRuns")

        NCPreferences.migrateLegacyKeys(from: legacy, to: preferences)

        #expect(preferences.bool(forKey: "Preferences_locationExplanationShown"))
        #expect(preferences.dictionary(forKey: "Preferences_photoFolderCovers") as? [String: [String]] == covers)
        #expect(preferences.integer(forKey: "Preferences_appRunCount") == 7)
        #expect(legacy.object(forKey: "locationExplanationShown") == nil)
        #expect(legacy.object(forKey: "photoFolderCovers") == nil)
        #expect(legacy.object(forKey: "numberOfRuns") == nil)
    }

    @Test("A value already saved in the preferences is kept")
    func keepsExistingPreference() {
        let (legacy, preferences) = makeDefaults()
        legacy.set(3, forKey: "numberOfRuns")
        preferences.set(10, forKey: "Preferences_appRunCount")

        NCPreferences.migrateLegacyKeys(from: legacy, to: preferences)

        #expect(preferences.integer(forKey: "Preferences_appRunCount") == 10)
        #expect(legacy.object(forKey: "numberOfRuns") == nil)
    }

    @Test("Nothing is written when there is nothing to move")
    func ignoresMissingValues() {
        let (legacy, preferences) = makeDefaults()

        NCPreferences.migrateLegacyKeys(from: legacy, to: preferences)

        for key in NCPreferences.legacyUserDefaultsKeys.values {
            #expect(preferences.object(forKey: "Preferences_\(key)") == nil)
        }
    }
}
