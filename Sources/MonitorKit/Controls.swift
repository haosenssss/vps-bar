import SwiftUI

struct SegmentedChoice<Value: Hashable>: View {
    let values: [Value]
    let selection: Value
    let title: (Value) -> String
    let select: (Value) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                let isSelected = value == selection
                Button { select(value) } label: {
                    Text(title(value))
                        .font(.poppins(11.5))
                        .foregroundStyle(isSelected ? Theme.surface : Theme.ink)
                        .padding(.horizontal, 10).padding(.vertical, 3)
                        .background(isSelected ? Theme.ink : .clear, in: .rect(cornerRadius: 5))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Theme.line))
    }
}

struct SolidButton: View {
    let title: String
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.poppins(12.5))
                .foregroundStyle(Theme.surface)
                .padding(.horizontal, 12).padding(.vertical, 4)
                .background(Theme.ink, in: .rect(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A text button that highlights under the pointer.
struct QuietButton: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.poppins(12.5))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(isHovered ? Theme.raised : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
