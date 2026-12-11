import SwiftUI
import UIKit

/// Google Calendar's eleven event colors, by the colorId Google stores on an
/// event. The hex values are the ones Google Calendar shows today; the API's
/// /colors endpoint still returns an older, paler set.
struct GoogleEventColor: Identifiable, Hashable {
    let id: String
    let name: String
    let hex: String

    var color: Color { Color(hex: hex) }
    var textHex: String { UIColor.readableTextHex(on: hex) }

    /// In the order Google Calendar's own color menu lists them.
    static let all: [GoogleEventColor] = [
        .init(id: "11", name: "Tomato", hex: "#d50000"),
        .init(id: "4", name: "Flamingo", hex: "#e67c73"),
        .init(id: "6", name: "Tangerine", hex: "#f4511e"),
        .init(id: "5", name: "Banana", hex: "#f6bf26"),
        .init(id: "2", name: "Sage", hex: "#33b679"),
        .init(id: "10", name: "Basil", hex: "#0b8043"),
        .init(id: "7", name: "Peacock", hex: "#039be5"),
        .init(id: "9", name: "Blueberry", hex: "#3f51b5"),
        .init(id: "1", name: "Lavender", hex: "#7986cb"),
        .init(id: "3", name: "Grape", hex: "#8e24aa"),
        .init(id: "8", name: "Graphite", hex: "#616161"),
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

    static func with(id: String?) -> GoogleEventColor? {
        id.flatMap { byID[$0] }
    }
}

/// A row of swatches for an event's color: the calendar's own color first,
/// then Google's eleven. Nil means the calendar's color.
struct EventColorPicker: View {
    @Binding var colorID: String?
    let calendarHex: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Color")
                Spacer()
                Text(GoogleEventColor.with(id: colorID)?.name ?? "Calendar color")
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 0) {
                swatch(nil, hex: calendarHex)
                ForEach(GoogleEventColor.all) { option in
                    swatch(option.id, hex: option.hex)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func swatch(_ id: String?, hex: String) -> some View {
        let selected = colorID == id
        let color = Color(hex: hex)
        return Button {
            colorID = id
        } label: {
            ZStack {
                Circle().fill(color)
                if id == nil {
                    // Marks the calendar's own color, as a ring inside the dot.
                    Circle()
                        .strokeBorder(.white.opacity(0.85), lineWidth: 1.5)
                        .padding(4)
                }
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color(hex: UIColor.readableTextHex(on: hex)))
                }
            }
            .frame(width: 20, height: 20)
            .overlay {
                if selected {
                    Circle().strokeBorder(color, lineWidth: 2).padding(-3)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(GoogleEventColor.with(id: id)?.name ?? "Calendar color")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
