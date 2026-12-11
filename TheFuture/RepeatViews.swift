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

    @EnvironmentObject private var store: EventStore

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
                        r.monthDays = []
                        r.months = []
                        r.pattern = nil
                        r.missingDay = .omit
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
                weeklySection
            case .monthly:
                monthlySections
            case .yearly:
                yearlySections
            case .daily:
                EmptyView()
            }

            adjustmentSections
        }
        .navigationTitle("Custom")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if recurrence == nil { recurrence = Recurrence(frequency: .daily) }
        }
    }

    // MARK: - Weekly

    private var weeklySection: some View {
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
    }

    // MARK: - Monthly

    /// Whether a monthly or yearly rule goes by weekdays (“the second Tuesday”).
    private var byWeekday: Binding<Bool> {
        Binding(
            get: { rule.wrappedValue.pattern != nil },
            set: { on in
                rule.wrappedValue.pattern = on ? WeekdayPattern.of(start, calendar: cal) : nil
            }
        )
    }

    private var pattern: Binding<WeekdayPattern> {
        Binding(
            get: { rule.wrappedValue.pattern ?? WeekdayPattern.of(start, calendar: cal) },
            set: { rule.wrappedValue.pattern = $0 }
        )
    }

    @ViewBuilder
    private var monthlySections: some View {
        Section {
            Picker("Repeat", selection: byWeekday) {
                Text("On Days of the Month").tag(false)
                Text("On Days of the Week").tag(true)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        if rule.wrappedValue.pattern != nil {
            WeekdayPatternSections(pattern: pattern, allowsGroups: true)
        } else {
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                    ForEach(1...31, id: \.self) { day in
                        Chip(title: "\(day)", isOn: selectedMonthDays.contains(day), shape: .circle) {
                            toggleMonthDay(day)
                        }
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                if selectedMonthDays.contains(where: { $0 > 28 }) && rule.wrappedValue.missingDay == .omit {
                    Text("Months without a chosen day skip it.")
                }
            }
            Section {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(1...7, id: \.self) { back in
                        Chip(title: back == 1 ? "Last" : "\(back)\(Recurrence.ordinalSuffix(back)) to last",
                             isOn: selectedMonthDays.contains(-back)) {
                            toggleMonthDay(-back)
                        }
                        .accessibilityLabel(Recurrence.fromEndName(-back).capitalized + " day")
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("From the End of the Month")
            } footer: {
                Text("“Last” is whichever day ends the month: the 28th, 29th, 30th, or 31st.")
            }
        }
    }

    // MARK: - Yearly

    @ViewBuilder
    private var yearlySections: some View {
        Section("In") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(1...12, id: \.self) { month in
                    Chip(title: cal.shortMonthSymbols[month - 1], isOn: selectedMonths.contains(month)) {
                        toggleMonth(month)
                    }
                    .accessibilityLabel(cal.monthSymbols[month - 1])
                }
            }
            .padding(.vertical, 4)
        }
        Section {
            Toggle("Days of the Week", isOn: byWeekday)
        } footer: {
            if rule.wrappedValue.pattern == nil {
                Text("On the \(cal.component(.day, from: start))\(Recurrence.ordinalSuffix(cal.component(.day, from: start))) of each chosen month.")
            }
        }
        if rule.wrappedValue.pattern != nil {
            WeekdayPatternSections(pattern: pattern, allowsGroups: selectedMonths.count == 1)
        }
    }

    // MARK: - Beyond Google's rules

    @ViewBuilder
    private var adjustmentSections: some View {
        Section {
            Picker("If on a Day Off", selection: rule.adjustment) {
                ForEach(DayAdjustment.allCases) { Text($0.title).tag($0) }
            }
            if rule.wrappedValue.adjustment != .none {
                Toggle("Weekends", isOn: Binding(
                    get: { !rule.wrappedValue.daysOff.weekdays.isEmpty },
                    set: { rule.wrappedValue.daysOff.weekdays = $0 ? [1, 7] : [] }
                ))
                Picker("Holidays", selection: Binding<String?>(
                    get: { rule.wrappedValue.daysOff.holidayCalendarIDs.first },
                    set: { rule.wrappedValue.daysOff.holidayCalendarIDs = $0.map { [$0] } ?? [] }
                )) {
                    Text("None").tag(String?.none)
                    ForEach(store.calendars) { calendar in
                        Text(calendar.name).tag(Optional(calendar.id))
                    }
                }
            }
        } header: {
            Text("Days Off")
        } footer: {
            Text(rule.wrappedValue.adjustment == .none
                 ? "Move dates that fall on weekends or holidays."
                 : rule.wrappedValue.adjustment.explanation + " A holiday is any day with an event on the holiday calendar.")
        }

        if showsMissingDay {
            Section {
                Picker("If the Date Doesn’t Exist", selection: rule.missingDay) {
                    ForEach(MissingDay.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("For dates some months don’t have, like the 31st in April or February 29.")
            }
        }

        if rule.wrappedValue.isAppGenerated {
            Section {
                Stepper(value: rule.horizonMonths, in: 3...120, step: 3) {
                    Text("Create \(rule.wrappedValue.horizonMonths) months ahead")
                }
            } footer: {
                Text("Google Calendar can’t express this, so the app creates each date as a single event and keeps them up to date whenever it opens. Change the series in this app; a change in Google affects one date.")
            }
        }
    }

    private var showsMissingDay: Bool {
        let r = rule.wrappedValue
        guard r.pattern == nil else { return false }
        switch r.frequency {
        case .monthly: return selectedMonthDays.contains { $0 > 28 }
        case .yearly: return cal.component(.day, from: start) > 28
        case .daily, .weekly: return false
        }
    }

    // MARK: - Selections

    /// Starting from the locale's first day of the week.
    private var orderedWeekdays: [Int] {
        (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
    }

    private var selectedWeekdays: Set<Int> {
        let days = rule.wrappedValue.weekdays
        return days.isEmpty ? [cal.component(.weekday, from: start)] : days
    }

    private var selectedMonthDays: Set<Int> {
        let days = rule.wrappedValue.monthDays
        return days.isEmpty ? [cal.component(.day, from: start)] : days
    }

    private var selectedMonths: Set<Int> {
        let months = rule.wrappedValue.months
        return months.isEmpty ? [cal.component(.month, from: start)] : months
    }

    private func toggleMonthDay(_ day: Int) {
        rule.wrappedValue.monthDays = Self.toggled(day, in: selectedMonthDays)
    }

    private func toggle(_ weekday: Int) {
        rule.wrappedValue.weekdays = Self.toggled(weekday, in: selectedWeekdays)
    }

    private func toggleMonth(_ month: Int) {
        var r = rule.wrappedValue
        r.months = Self.toggled(month, in: selectedMonths)
        // “The last weekday” only means “of the month” when there's one month.
        if r.months.count > 1, let p = r.pattern, p.days.isGroup {
            r.pattern = WeekdayPattern(positions: p.positions, days: .specific([cal.component(.weekday, from: start)]))
        }
        rule.wrappedValue = r
    }

    /// Adds or removes `value`, never leaving the set empty.
    static func toggled(_ value: Int, in set: Set<Int>) -> Set<Int> {
        var set = set
        if set.contains(value) {
            if set.count > 1 { set.remove(value) }
        } else {
            set.insert(value)
        }
        return set
    }
}

/// “The [first, third…] [Monday… / day / weekday / weekend day]”.
struct WeekdayPatternSections: View {
    @Binding var pattern: WeekdayPattern
    let allowsGroups: Bool

    private var cal: Calendar { Calendar.current }

    var body: some View {
        Section("The") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                ForEach(WeekdayPattern.allPositions, id: \.self) { position in
                    Chip(title: Self.positionTitle(position), isOn: pattern.positions.contains(position)) {
                        pattern.positions = CustomRepeatView.toggled(position, in: pattern.positions)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                ForEach(orderedWeekdays, id: \.self) { weekday in
                    Chip(title: cal.shortWeekdaySymbols[weekday - 1], isOn: specificDays.contains(weekday)) {
                        let current = pattern.days.isGroup ? [] : specificDays
                        pattern.days = .specific(current.isEmpty ? [weekday] : CustomRepeatView.toggled(weekday, in: current))
                    }
                    .accessibilityLabel(cal.weekdaySymbols[weekday - 1])
                }
            }
            .padding(.vertical, 4)
            if allowsGroups {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                    Chip(title: "Day", isOn: pattern.days == .day) { pattern.days = .day }
                    Chip(title: "Weekday", isOn: pattern.days == .weekday) { pattern.days = .weekday }
                    Chip(title: "Weekend Day", isOn: pattern.days == .weekendDay) { pattern.days = .weekendDay }
                }
                .padding(.vertical, 4)
            }
        } footer: {
            Text(pattern.positions.contains(5)
                 ? "Repeats on " + pattern.description(calendar: cal) + ". Months without a fifth one skip it."
                 : "Repeats on " + pattern.description(calendar: cal) + ".")
        }
    }

    private var specificDays: Set<Int> {
        if case .specific(let days) = pattern.days { return days }
        return []
    }

    private var orderedWeekdays: [Int] {
        (0..<7).map { (cal.firstWeekday - 1 + $0) % 7 + 1 }
    }

    static func positionTitle(_ position: Int) -> String {
        switch position {
        case -1: "Last"
        default: "\(position)\(Recurrence.ordinalSuffix(position))"
        }
    }
}

/// A selectable rounded button in the day and month grids.
struct Chip: View {
    enum Style { case circle, capsule }

    let title: String
    let isOn: Bool
    var shape: Style = .capsule
    let action: () -> Void

    init(title: String, isOn: Bool, shape: Style = .capsule, action: @escaping () -> Void) {
        self.title = title
        self.isOn = isOn
        self.shape = shape
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(shape == .circle ? .body.monospacedDigit() : .footnote)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: shape == .circle ? 40 : 36)
                .foregroundStyle(isOn ? Color.white : Color.primary)
                .background {
                    if shape == .circle {
                        Circle().fill(isOn ? Color.accentColor : Color.clear)
                    } else {
                        Capsule().fill(isOn ? Color.accentColor : Color(.tertiarySystemFill))
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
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

    private var kindName: String {
        switch recurrence.end {
        case .never: "Never"
        case .onDate: "On Date"
        case .afterCount: "After"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("End repeat")
                Spacer(minLength: 12)
                Menu {
                    Picker("End Repeat", selection: kind) {
                        Text("Never").tag(Kind.never)
                        Text("On Date").tag(Kind.onDate)
                        Text("After").tag(Kind.afterCount)
                    }
                } label: {
                    PaneValue(text: kindName, chevron: "chevron.up.chevron.down")
                        .contentShape(Rectangle())
                }
            }
            switch recurrence.end {
            case .never:
                EmptyView()
            case .onDate(let day):
                HStack {
                    Text("End date")
                    Spacer(minLength: 12)
                    DatePicker(
                        "End Date",
                        selection: Binding(get: { day }, set: { recurrence.end = .onDate($0) }),
                        in: Calendar.current.startOfDay(for: earliest ?? start)...,
                        displayedComponents: [.date]
                    )
                    .labelsHidden()
                }
            case .afterCount(let count):
                Stepper(value: Binding(get: { count }, set: { recurrence.end = .afterCount($0) }), in: 1...999) {
                    Text(count == 1 ? "1 time" : "\(count) times")
                        .monospacedDigit()
                }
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
