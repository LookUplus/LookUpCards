import SwiftUI

struct GlassSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var keyboardFocused: Bool

        private let segmentHeight: CGFloat = 26
    private let spacing: CGFloat = 2

    let fixedWidth: CGFloat?

    init(_ title: String, selection: Binding<Value>, options: [(Value, String)], width: CGFloat? = 76) {
        self.title = title
        _selection = selection
        self.options = options
        self.fixedWidth = width
    }

    private static var trackColor: Color { Art.color(0xECE9F2, 0x232635) }
    private static var highlightColor: Color { Art.color(0xFCE6DD, 0x503A3B) }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(options.indices, id: \.self) { index in
                segment(at: index)
            }
        }
        .padding(3)
        .background(Self.trackColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(keyboardFocused ? Art.warmInk.opacity(0.7) : Art.stroke, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .fixedSize()
        .focusable(interactions: .edit)
        .focusEffectDisabled()
        .focused($keyboardFocused)
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard let index = options.firstIndex(where: { $0.value == selection }) else { return .ignored }
            let forward = (press.key == .rightArrow) == (layoutDirection == .leftToRight)
            let next = index + (forward ? 1 : -1)
            if options.indices.contains(next) { selection = options[next].value }
            return .handled
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(at index: Int) -> some View {
        let option = options[index]
        let selected = selection == option.value
        return Button {
            selection = option.value
            keyboardFocused = true
        } label: {
            Text(option.label)
                .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Art.warmInk : Art.muted)
                .lineLimit(1)
                .padding(.horizontal, fixedWidth == nil ? 10 : 0)
                .frame(width: fixedWidth, height: segmentHeight)
                .frame(minWidth: fixedWidth == nil ? 56 : nil, minHeight: segmentHeight)
                .background(selected ? Self.highlightColor : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
