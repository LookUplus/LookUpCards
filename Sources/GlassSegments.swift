import SwiftUI

struct GlassSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var keyboardFocused: Bool
    @State private var hoveredIndex: Int?

    private let segmentWidth: CGFloat = 76
    private let segmentHeight: CGFloat = 28
    private let spacing: CGFloat = 2

    init(_ title: String, selection: Binding<Value>, options: [(Value, String)]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    var body: some View {
        if #available(macOS 26, *) {
            glassControl
        } else {
            Picker(title, selection: $selection) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    Text(option.label).tag(option.value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    @available(macOS 26, *)
    private var glassControl: some View {
        HStack(spacing: spacing) {
            ForEach(options.indices, id: \.self) { index in
                segment(at: index)
            }
        }
        .background(alignment: .leading) {
            if let index = options.firstIndex(where: { $0.value == selection }) {
                let direction: CGFloat = layoutDirection == .leftToRight ? 1 : -1
                Color.clear
                    .frame(width: segmentWidth, height: segmentHeight)
                    .glassEffect(.regular.tint(Art.coral.opacity(0.36)), in: .capsule)
                    .offset(x: direction * CGFloat(index) * (segmentWidth + spacing))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .padding(3)
        .background(Art.surface.opacity(0.76), in: Capsule())
        .overlay {
            Capsule().strokeBorder(keyboardFocused ? Art.warmInk.opacity(0.7) : Art.stroke.opacity(0.8))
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
        .animation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    @available(macOS 26, *)
    private func segment(at index: Int) -> some View {
        let option = options[index]
        let selected = selection == option.value
        return Button {
            selection = option.value
            keyboardFocused = true
        } label: {
            Text(option.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected || hoveredIndex == index ? Art.ink : Art.muted)
                .lineLimit(1)
                .frame(width: segmentWidth, height: segmentHeight)
                .background {
                    if !selected {
                        Capsule()
                            .fill(Art.ink.opacity(hoveredIndex == index ? 0.085 : 0))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hoveredIndex == index)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { over in
            if over { hoveredIndex = index }
            else if hoveredIndex == index { hoveredIndex = nil }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
