import SwiftUI

/// Names for time zones, as the editor and details pane show them.
enum TimeZoneNames {
    /// "New York", "Ho Chi Minh", "UTC".
    static func city(_ zone: TimeZone) -> String {
        let id = zone.identifier
        guard id.contains("/") else { return id }
        return String(id.split(separator: "/").last ?? Substring(id)).replacingOccurrences(of: "_", with: " ")
    }

    /// "Europe", "America · Argentina".
    static func region(_ zone: TimeZone) -> String {
        zone.identifier.split(separator: "/").dropLast().map { $0.replacingOccurrences(of: "_", with: " ") }.joined(separator: " · ")
    }

    /// "GMT+5:30", "GMT−8", "GMT".
    static func offset(_ zone: TimeZone, at date: Date = Date()) -> String {
        let seconds = zone.secondsFromGMT(for: date)
        guard seconds != 0 else { return "GMT" }
        let minutes = abs(seconds) / 60
        let sign = seconds < 0 ? "−" : "+"
        let hours = "GMT\(sign)\(minutes / 60)"
        return minutes % 60 == 0 ? hours : hours + String(format: ":%02d", minutes % 60)
    }

    /// "Pacific Time", from the system, or nil.
    static func longName(_ zone: TimeZone) -> String? {
        zone.localizedName(for: .generic, locale: .current)
    }

    /// The editor's Time zone row: "London", or "London → New York".
    static func summary(start: TimeZone, end: TimeZone, at date: Date) -> String {
        start.identifier == end.identifier ? city(start) : "\(city(start)) → \(city(end))"
    }

    /// "9:00 AM", on `zone`'s clock.
    static func time(_ date: Date, in zone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: zone))
    }

    /// "Tue, Dec 10, 9:00 AM", on `zone`'s clock.
    static func dayAndTime(_ date: Date, in zone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(timeZone: zone).weekday(.abbreviated).month(.abbreviated).day().hour().minute())
    }
}

/// The editor's Time zone screen: one zone for the event, or separate
/// zones for its start and end, like Google Calendar on the web.
struct TimeZoneOptionsView: View {
    @Binding var draft: EventDraft
    @State private var separate: Bool

    init(draft: Binding<EventDraft>) {
        _draft = draft
        _separate = State(initialValue: draft.wrappedValue.hasSeparateTimeZones)
    }

    var body: some View {
        List {
            Section {
                // Like Apple Calendar's Floating: the same clock time in any zone.
                Toggle("Floating", isOn: Binding(
                    get: { draft.isFloating },
                    set: { on in
                        if on { separate = false }
                        draft.setFloating(on)
                    }
                ))
            }

            if !draft.isFloating {
                zoneSections
            }
        }
        .navigationTitle("Time Zone")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var zoneSections: some View {
            Section {
                Toggle("Separate start and end time zones", isOn: Binding(
                    get: { separate },
                    set: { on in
                        separate = on
                        if !on { draft.setEndTimeZone(draft.startZone) }
                    }
                ))
            }

            Section {
                zoneLink(separate ? "Start time zone" : "Time zone", zone: draft.startZone, at: draft.start) {
                    // With separate zones, the end keeps its own.
                    draft.setStartTimeZone($0, movingEnd: !separate)
                }
                if separate {
                    zoneLink("End time zone", zone: draft.endZone, at: draft.end) {
                        draft.setEndTimeZone($0)
                    }
                }
            }

            if draft.startZone.secondsFromGMT(for: draft.start) != TimeZone.current.secondsFromGMT(for: draft.start)
                || draft.endZone.secondsFromGMT(for: draft.end) != TimeZone.current.secondsFromGMT(for: draft.end) {
                Section("In your time zone (\(TimeZoneNames.city(.current)))") {
                    LabeledContent("Starts", value: TimeZoneNames.dayAndTime(draft.start, in: .current))
                    LabeledContent("Ends", value: TimeZoneNames.dayAndTime(draft.end, in: .current))
                }
            }
    }

    private func zoneLink(_ title: String, zone: TimeZone, at date: Date, pick: @escaping (TimeZone) -> Void) -> some View {
        NavigationLink {
            TimeZonePickerView(selection: zone, suggested: [draft.startZone, draft.endZone], onPick: pick)
                .navigationTitle(title)
        } label: {
            LabeledContent(title) {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(TimeZoneNames.city(zone))
                    Text(TimeZoneNames.offset(zone, at: date))
                        .font(.caption)
                }
            }
        }
    }
}

/// A searchable list of every zone, with this device's and the event's first.
struct TimeZonePickerView: View {
    let selection: TimeZone
    var suggested: [TimeZone] = []
    let onPick: (TimeZone) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private static let all: [TimeZone] = TimeZone.knownTimeZoneIdentifiers
        .compactMap(TimeZone.init(identifier:))
        .sorted { TimeZoneNames.city($0) < TimeZoneNames.city($1) }

    private var top: [TimeZone] {
        var seen: Set<String> = []
        return ([TimeZone.current] + suggested).filter { seen.insert($0.identifier).inserted }
    }

    private var matches: [TimeZone] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Self.all }
        return Self.all.filter { zone in
            zone.identifier.replacingOccurrences(of: "_", with: " ").localizedCaseInsensitiveContains(q)
                || (TimeZoneNames.longName(zone)?.localizedCaseInsensitiveContains(q) ?? false)
                || zone.abbreviation()?.localizedCaseInsensitiveContains(q) == true
                || TimeZoneNames.offset(zone).replacingOccurrences(of: "−", with: "-").localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        List {
            if query.isEmpty {
                Section {
                    ForEach(top, id: \.identifier) { zone in
                        row(zone, note: zone.identifier == TimeZone.current.identifier ? "This iPhone" : nil)
                    }
                }
            }
            Section {
                ForEach(matches, id: \.identifier) { zone in
                    row(zone, note: nil)
                }
            } header: {
                if query.isEmpty { Text("All time zones") }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "City, zone or GMT offset")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ zone: TimeZone, note: String?) -> some View {
        Button {
            onPick(zone)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(TimeZoneNames.city(zone))
                        .foregroundStyle(.primary)
                    Text([note, TimeZoneNames.longName(zone), TimeZoneNames.region(zone)]
                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(TimeZoneNames.offset(zone))
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                if zone.identifier == selection.identifier {
                    Image(systemName: "checkmark").foregroundStyle(.tint)
                }
            }
        }
    }
}

/// The drag readout on the clock of the zone of the time being dragged.
/// Reads the readout here, not in the editor, so the form doesn't redraw
/// on every frame of a drag.
struct ZonedTimeScrubOverlay: View {
    let state: TimeScrubState
    let startZone: TimeZone
    let endZone: TimeZone

    var body: some View {
        TimeScrubOverlay(state: state)
            .environment(\.timeZone, state.readout?.label == "Ends" ? endZone : startZone)
    }
}
