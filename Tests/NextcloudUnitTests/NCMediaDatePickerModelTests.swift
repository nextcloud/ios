// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import Testing
@testable import Nextcloud

@Suite("Media date picker model")
@MainActor
struct NCMediaDatePickerModelTests {
    private let yearMonths = [
        NCYearMonth(year: 2026, month: 7),
        NCYearMonth(year: 2026, month: 3),
        NCYearMonth(year: 2019, month: 11),
        NCYearMonth(year: 2019, month: 2),
        NCYearMonth(year: 2014, month: 6)
    ]

    @Test
    func listsEachYearOnceNewestFirst() {
        let model = NCMediaDatePickerModel(availableYearMonths: yearMonths, selectedYearMonth: nil)

        #expect(model.years == [2026, 2019, 2014])
        #expect(model.months(in: 2019) == [11, 2])
        #expect(model.months(in: 2020).isEmpty)
    }

    @Test
    func changingYearPicksClosestMonthWithMedia() {
        let model = NCMediaDatePickerModel(
            availableYearMonths: yearMonths,
            selectedYearMonth: NCYearMonth(year: 2026, month: 3)
        )

        model.selectYear(2019)
        #expect(model.selectedYearMonth == NCYearMonth(year: 2019, month: 2))

        model.selectYear(2014)
        #expect(model.selectedYearMonth == NCYearMonth(year: 2014, month: 6))
    }

    @Test
    func changingMonthKeepsYear() {
        let model = NCMediaDatePickerModel(
            availableYearMonths: yearMonths,
            selectedYearMonth: NCYearMonth(year: 2019, month: 2)
        )

        model.selectMonth(11)
        #expect(model.selectedYearMonth == NCYearMonth(year: 2019, month: 11))
    }

    @Test
    func wheelSelectionsGoThroughTheSameRules() {
        let model = NCMediaDatePickerModel(
            availableYearMonths: yearMonths,
            selectedYearMonth: NCYearMonth(year: 2026, month: 3)
        )

        model.selectedYear = 2019
        #expect(model.selectedYear == 2019)
        #expect(model.selectedMonth == 2)

        model.selectedMonth = 11
        #expect(model.selectedYearMonth == NCYearMonth(year: 2019, month: 11))
    }
}
