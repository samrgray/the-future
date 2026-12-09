import SwiftUI

/// The Repeat screen: Never, the common choices, or Custom.
struct RepeatOptionsView: View {
    @Binding var recurrence: Recurrence?
    let start: Date
    /// False for an existing series: to stop one, end it on a date or delete it.
    var allowsNever = true

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                if allowsNever {
                    row("Never", selected: recurrence == nil) {
                        recurrence = nil
                    }
                }
                ForEach(Recurrence.Preset.allCases) { preset in
                    row(preset.title, selected: recurrence != nil && recurrence?.preset == preset) {
                        var chosen = preset.recurrence
                        chosen.end = recurrence?.end ?? .never
                        recurrence = chosen
                    }
                }
            }
            Section {
                NavigationLink {
                    CustomRepeatView(recurrence: $recurrence, start: start)
                } label: {
                    HStack {
                        Text("Custom")
                        Spacer()
                        if let recurrence, recurrence.preset == nil {
                            Text(recurrence.summary(start: start))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
            }
        }
        .navigationTitle("Repeat")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
    }
}

/// Frequency, interval, and which days.
struct CustomRepeatView: View {
    @Binding var recurrence: Recurrence?
    let start: Date

    private var cal: Calendar { Calendar.current }

    private var rule: Binding<Recurrence> {
        Binding(
            get: { recurrence ?? Recurrence(frequency: .daily) },
            set: { recurrence = $0 }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker("Frequency", selection: Binding(
                    get: { rule.wrappedValue.frequency },
                    set: { frequency in
                        var r = rule.wrappedValue
                        guard r.frequency != frequency else { return }
                        r.frequency = frequency
                        r.weekdays = []
                        r.monthlyByWeekday = false
                        r.monthDays = []
                        rule.wrappedValue = r
                    }
                )) {
                    Text("Daily").tag(Recurrence.Frequency.daily)
                    Text("Weekly").tag(Recurrence.Frequency.weekly)
                    Text("Monthly").tag(Recurrence.Frequency.monthly)
                    Text("Yearly").tag(Recurrence.Frequency.yearly)
                }
                Stepper(value: rule.interval, in: 1...99) {
                    let r = rule.wrappedValue
                    Text(r.interval == 1
                         ? "Every \(r.frequency.unit(plural: false))"
                         : "Every \(r.interval) \(r.frequency.unit(plural: true))")
                }
            } footer: {
                Text(rule.wrappedValue.summary(start: start) + ".")
            }

            switch rule.wrappedValue.frequency {
            case .weekly:
                Section("On") {
                    ForEach(orderedWeekdays, id: \.self) { weekday in
                        Button {
                            toggle(weekday)
                        } label: {
                            HStack {
                                Text(cal.weekdaySymbols[weekday - 1]).foregroundStyle(.primary)
                                Spacer()
                                if selectedWeekdays.contains(weekday) {
                                    Image(systemName: "checkmark").foregroundStyle(.tint)
                                }
                            }
                        }
                    }
                }
            case .monthly:
                Section {
                    Picker("Repeat", selection: rule.monthlyByWeekday) {
                        Text("On Days of the Month").tag(false)
                        Text("Each month " + Recurrence.weekdayOrdinalDescription(of: start)).tag(true)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                if !rule.wrappedValue.monthlyByWeekday {
                    Section {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                            ForEach(1...31, id: \.self) { day in
                                let on = selectedMonthDays.contains(day)
                                Button {
                                    toggleMonthDay(day)
                                } label: {
                                    Text("\(day)")
                                        .font(.body.monospacedDigit())
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .foregroundStyle(on ? Color.white : Color.primary)
                                        .background(on ? Color.accentColor : Color.clear, in: Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 4)
                    } footer: {
                        if selectedMonthDays.contains(where: { $0 > 28 }) {
                            Text("Months without a chosen day skip it.")
                        }
                    }
                    Section {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                            ForEach(1...7, id: \.self) { back in
                                let day = -back
                                let on = selectedMonthDays.contains(day)
                                Button {
                                    toggleMonthDay(day)
                                } label: {
                                    Text(back == 1 ? "Last" : "\(back)\(Self.ordinalSuffix(back)) to last")
                                        .font(.footnote)
                                        .frame(maxWidth: .infinity, minHeight: 36)
                                        .foregroundStyle(on ? Color.white : Color.primary)
                                        .background(on ? Color.accentColor : Color.clear, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Recurrence.fromEndName(day).capitalized + " day")
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                        .padding(.vertical, 4)
                    } header: {
                        Text("From the End of the Month")
                    } footer: {
                        Text("“Last” is whichever day ends the month: the 28th, 29th, 30th, or 31st.")
                    }
                }
            case .daily, .yearly:
                EmptyView()
            }
        }
        .navigationTitle("Custom")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if recurrence == nil { recurrence = Recurrence(frequency: .daily) }
        }
    }

    /// Starting from the locale's first day of the week.
    private var orderedWeekdays: [Int] {
        (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
    }

    private var selectedWeekdays: Set<Int> {
        let days = rule.wrappedValue.weekdays
        return days.isEmpty ? [cal.component(.weekday, from: start)] : days
    }

    private static func ordinalSuffix(_ n: Int) -> String {
        switch n {
        case 2: "nd"
        case 3: "rd"
        default: "th"
        }
    }

    private var selectedMonthDays: Set<Int> {
        let days = rule.wrappedValue.monthDays
        return days.isEmpty ? [cal.component(.day, from: start)] : days
    }

    private func toggleMonthDay(_ day: Int) {
        var days = selectedMonthDays
        if days.contains(day) {
            guard days.count > 1 else { return }
            days.remove(day)
        } else {
            days.insert(day)
        }
        rule.wrappedValue.monthDays = days
    }

    private func toggle(_ weekday: Int) {
        var days = selectedWeekdays
        if days.contains(weekday) {
            guard days.count > 1 else { return }
            days.remove(weekday)
        } else {
            days.insert(weekday)
        }
        rule.wrappedValue.weekdays = days
    }
}

/// End Repeat: never, on a date, or after a number of times.
struct EndRepeatRows: View {
    @Binding var recurrence: Recurrence
    let start: Date
    /// The earliest end date allowed: the series' first day when it already exists.
    var earliest: Date? = nil

    private enum Kind: Hashable { case never, onDate, afterCount }

    private var kind: Binding<Kind> {
        Binding(
            get: {
                switch recurrence.end {
                case .never: .never
                case .onDate: .onDate
                case .afterCount: .afterCount
                }
            },
            set: { kind in
                switch kind {
                case .never: recurrence.end = .never
                case .onDate: recurrence.end = .onDate(defaultEndDate)
                case .afterCount: recurrence.end = .afterCount(10)
                }
            }
        )
    }

    var body: some View {
        Picker("End Repeat", selection: kind) {
            Text("Never").tag(Kind.never)
            Text("On Date").tag(Kind.onDate)
            Text("After").tag(Kind.afterCount)
        }
        switch recurrence.end {
        case .never:
            EmptyView()
        case .onDate(let day):
            DatePicker(
                "End Date",
                selection: Binding(get: { day }, set: { recurrence.end = .onDate($0) }),
                in: Calendar.current.startOfDay(for: earliest ?? start)...,
                displayedComponents: [.date]
            )
        case .afterCount(let count):
            Stepper(value: Binding(get: { count }, set: { recurrence.end = .afterCount($0) }), in: 1...999) {
                Text(count == 1 ? "1 time" : "\(count) times")
            }
        }
    }

    /// A guess at a useful default, scaled to how often it repeats.
    private var defaultEndDate: Date {
        let cal = Calendar.current
        let (component, value): (Calendar.Component, Int) = switch recurrence.frequency {
        case .daily, .weekly: (.month, 3)
        case .monthly: (.year, 1)
        case .yearly: (.year, 5)
        }
        return cal.date(byAdding: component, value: value * recurrence.interval, to: cal.startOfDay(for: start)) ?? start
    }
}
