// SPDX-FileCopyrightText: Nextcloud GmbH
// SPDX-FileCopyrightText: 2026 Marino Faggiana
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

@MainActor
final class NCMediaDatePickerViewController: UIHostingController<NCMediaDatePickerView> {
    private let model: NCMediaDatePickerModel

    var onDateSelected: ((NCYearMonth) -> Void)? {
        get {
            model.onDateSelected
        }
        set {
            model.onDateSelected = newValue
        }
    }

    init(
        availableYearMonths: [NCYearMonth],
        selectedYearMonth: NCYearMonth?
    ) {
        let model = NCMediaDatePickerModel(
            availableYearMonths: availableYearMonths,
            selectedYearMonth: selectedYearMonth
        )

        self.model = model

        super.init(
            rootView: NCMediaDatePickerView(model: model)
        )

        if #available(iOS 26.0, *) {
            view.backgroundColor = .clear
        } else {
            // Older sheets need an opaque host background behind both the title and wheel.
            view.backgroundColor = .systemBackground
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

// MARK: - Model

@MainActor
final class NCMediaDatePickerModel: ObservableObject {
    let availableYearMonths: [NCYearMonth]

    @Published var selectedYearMonth: NCYearMonth?

    var onDateSelected: ((NCYearMonth) -> Void)?

    init(
        availableYearMonths: [NCYearMonth],
        selectedYearMonth: NCYearMonth?
    ) {
        self.availableYearMonths = availableYearMonths

        if let selectedYearMonth,
           availableYearMonths.contains(selectedYearMonth) {
            self.selectedYearMonth = selectedYearMonth
        } else {
            self.selectedYearMonth = availableYearMonths.first
        }
    }

    /// Years that have media, in the same order as `availableYearMonths` (newest first).
    var years: [Int] {
        var seen = Set<Int>()
        return availableYearMonths.map(\.year).filter { seen.insert($0).inserted }
    }

    /// Months of `year` that have media, in the same order as `availableYearMonths`.
    func months(in year: Int) -> [Int] {
        availableYearMonths.filter { $0.year == year }.map(\.month)
    }

    /// Selects `year`, keeping the current month when it has media in that year,
    /// otherwise the closest month that does.
    func selectYear(_ year: Int) {
        let months = months(in: year)
        let currentMonth = selectedYearMonth?.month ?? 1

        guard let month = months.min(by: { abs($0 - currentMonth) < abs($1 - currentMonth) }) else {
            return
        }

        selectedYearMonth = NCYearMonth(year: year, month: month)
    }

    /// The selected year, for the year wheel; changing it goes through `selectYear(_:)`.
    var selectedYear: Int {
        get { selectedYearMonth?.year ?? 0 }
        set { selectYear(newValue) }
    }

    /// The selected month, for the month wheel; changing it goes through `selectMonth(_:)`.
    var selectedMonth: Int {
        get { selectedYearMonth?.month ?? 0 }
        set { selectMonth(newValue) }
    }

    func selectMonth(_ month: Int) {
        guard let year = selectedYearMonth?.year else {
            return
        }

        selectedYearMonth = NCYearMonth(year: year, month: month)
    }

    func monthTitle(_ month: Int) -> String {
        let symbols = Calendar.current.standaloneMonthSymbols

        guard symbols.indices.contains(month - 1) else {
            return "\(month)"
        }

        return symbols[month - 1]
    }

    /// Whether the current locale writes the month before the year (e.g. "July 2026" vs "2026年7月").
    var isMonthFirst: Bool {
        guard let format = DateFormatter.dateFormat(fromTemplate: "MMMMy", options: 0, locale: .current),
              let monthIndex = format.firstIndex(of: "M"),
              let yearIndex = format.firstIndex(of: "y") else {
            return true
        }

        return monthIndex < yearIndex
    }
}

// MARK: - View

struct NCMediaDatePickerView: View {
    @ObservedObject var model: NCMediaDatePickerModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(NSLocalizedString("_select_date_", comment: ""))
                    .font(.headline)
                    .lineLimit(1)

                // The close button sits on the leading side, as in system sheets.
                HStack {
                    Button {
                        dismiss()
                    } label: {
                        // A text label, hidden on screen, so VoiceOver reads "Close".
                        Label(NSLocalizedString("_close_", comment: ""), systemImage: "xmark")
                            .labelStyle(.iconOnly)
                            .font(.headline)
                            .frame(width: 24, height: 24)
                    }
                    .modifier(NCMediaCloseButtonStyle())
                    .frame(minWidth: 44, minHeight: 44)

                    Spacer()
                }
            }
            .frame(minHeight: 52)
            .padding(.horizontal, 16)

            HStack(spacing: 0) {
                if model.isMonthFirst {
                    monthPicker
                    yearPicker
                } else {
                    yearPicker
                    monthPicker
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            .onChange(of: model.selectedYearMonth) { _, selectedYearMonth in
                guard let selectedYearMonth else {
                    return
                }

                model.onDateSelected?(selectedYearMonth)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var yearPicker: some View {
        Picker(
            NSLocalizedString("_year_", comment: ""),
            selection: $model.selectedYear
        ) {
            ForEach(model.years, id: \.self) { year in
                // Plain text, so the year is not shown with a grouping separator ("2,026").
                Text(verbatim: String(year))
                    .tag(year)
            }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .frame(maxWidth: .infinity)
        .clipped()
    }

    private var monthPicker: some View {
        Picker(
            NSLocalizedString("_month_", comment: ""),
            selection: $model.selectedMonth
        ) {
            ForEach(model.months(in: model.selectedYearMonth?.year ?? 0), id: \.self) { month in
                Text(model.monthTitle(month))
                    .tag(month)
            }
        }
        .pickerStyle(.wheel)
        .labelsHidden()
        .frame(maxWidth: .infinity)
        .clipped()
    }
}

private struct NCMediaCloseButtonStyle: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
        } else {
            content
                .buttonStyle(.plain)
        }
    }
}

#if DEBUG
#Preview("Media Date Picker") {
    NCMediaDatePickerView(
        model: NCMediaDatePickerModel(
            availableYearMonths: [
                NCYearMonth(year: 2026, month: 7),
                NCYearMonth(year: 2026, month: 6),
                NCYearMonth(year: 2026, month: 5),
                NCYearMonth(year: 2026, month: 4),
                NCYearMonth(year: 2026, month: 3),
                NCYearMonth(year: 2026, month: 2),
                NCYearMonth(year: 2026, month: 1),
                NCYearMonth(year: 2025, month: 12),
                NCYearMonth(year: 2025, month: 11),
                NCYearMonth(year: 2019, month: 8),
                NCYearMonth(year: 2014, month: 3)
            ],
            selectedYearMonth: NCYearMonth(year: 2026, month: 7)
        )
    )
    .frame(height: 340)
}
#endif
