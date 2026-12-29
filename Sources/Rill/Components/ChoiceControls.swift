import SwiftUI

struct RillSelect<Value: Hashable>: View {
    let title: String
    let value: String
    @Binding var selection: Value
    var size: RillControlSize?
    @SwiftUI.Environment(\.controlSize) private var controlSize
    let options: [(Value, String)]
    var optionColor: ((Value) -> Color)?

    var body: some View {
        RillChoiceButton(
            title: title, selection: $selection, options: options, optionColor: optionColor
        ) {
            HStack(spacing: 6) {
                Text(value).font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(optionColor?(selection) ?? .primary)
                Spacer(minLength: 0)
                RillChevron()
                    .font(.caption.bold()).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(RillButtonStyle(size: size ?? (controlSize == .small ? .compact : .standard)))
        .accessibilityValue(value)
        .help(value)
    }
}

/// Keep the same picker interaction for the method, overflow tabs and form fields.
struct RillChoiceButton<Value: Hashable, Label: View>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var optionColor: ((Value) -> Color)?
    var extra: (title: String, action: () -> Void)?
    @ViewBuilder var label: () -> Label
    @ViewState private var showing = false

    var body: some View {
        Button {
            showing = true
        } label: {
            label()
        }
        .environment(\.rillExpanded, showing)
        .accessibilityLabel(title)
        .accessibilityHint("Show choices")
        #if DEBUG
            .background {
                if RillPreview.checkingControls { ControlProbe(name: "picker." + title) }
            }
        #endif
        .rillDropdown(isPresented: $showing) { limit, close in
            RillChoiceList(
                title: title, selection: $selection, options: options, optionColor: optionColor,
                extra: extra, maxHeight: limit, close: close)
        }
    }
}

/// Keep a single trailing checkmark so the header and all values have the same inset.
struct RillChoiceList<Value: Hashable>: View {
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var optionColor: ((Value) -> Color)?
    var extra: (title: String, action: () -> Void)?
    let maxHeight: CGFloat
    let close: () -> Void
    @ViewState private var cursor: Int?
    @ViewState private var position = ScrollPosition(idType: Int.self)
    @ViewState private var hovered: Int?
    @ViewState private var prefix = ""
    @ViewState private var lastTyped = Date.distantPast
    @FocusState private var focused: Bool
    private let rowHeight = RillControlSize.standard.height
    private var count: Int { options.count + (extra == nil ? 0 : 1) }

    private var showsHeading: Bool { maxHeight >= 136 }
    private var listHeight: CGFloat {
        min(rowHeight * CGFloat(min(count, 9)), maxHeight - (showsHeading ? 56 : 16))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsHeading {
                Text(title).font(.headline).foregroundStyle(.secondary)
                    .lineLimit(1).padding(.horizontal, 10).frame(height: 27)
                    .accessibilityAddTraits(.isHeader)
                Divider().padding(.horizontal, 10).frame(height: 1)
            }
            if count == 0 {
                Text("No options available").foregroundStyle(.secondary).padding(10)
            } else {
                // Keyboard navigation and scrollbar dragging share one position. A
                // type-ahead jump can target a row before the lazy stack creates it.
                RillScrollView(position: $position) {
                    LazyVStack(spacing: 0) {
                        ForEach(0..<count, id: \.self) { index in
                            row(index)
                        }
                    }
                    .scrollTargetLayout()
                }
                .frame(height: listHeight)
                .onAppear {
                    if let index = options.firstIndex(where: { $0.0 == selection }) {
                        position.scrollTo(id: index, anchor: .center)
                    }
                }
                .onChange(of: cursor) { _, index in
                    if let index { position.scrollTo(id: index) }
                }
            }
        }
        .padding(8).frame(width: options.contains { $0.1.count > 23 } ? 320 : 240)
        .accessibilityLabel(title)
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        .onExitCommand(perform: close)
        .onKeyPress(action: navigate)
        #if DEBUG
            .background {
                if RillPreview.checkingControls { ControlProbe(name: "choices") }
            }
        #endif
    }

    private func row(_ index: Int) -> some View {
        let custom = index == options.count
        let name = custom ? (extra?.title ?? "") : options[index].1
        let selected = !custom && options[index].0 == selection
        let color = custom ? nil : optionColor?(options[index].0)
        return Button {
            choose(index)
        } label: {
            HStack(spacing: 8) {
                Text(name).font(.system(size: 14, weight: selected ? .semibold : .regular))
                    .foregroundStyle(color ?? .primary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark").font(.body.bold())
                        .foregroundStyle(color ?? accent).accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10).padding(
                .trailing, CGFloat(count) * rowHeight > listHeight ? 10 : 0
            ).frame(
                height: rowHeight
            )
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).fill(
                        (color ?? accent).opacity(color == nil ? 0.12 : 0.08))
                }
                DropdownHighlight(active: (cursor ?? hovered) == index)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(radius: 9, showsGlass: false))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { over in
            if over { hovered = index } else if hovered == index { hovered = nil }
        }
        .help(name)
        #if DEBUG
            .background {
                if RillPreview.checkingControls {
                    ControlProbe(name: "choice." + name, selected: selected)
                }
            }
        #endif
    }

    private func choose(_ index: Int) {
        close()
        if options.indices.contains(index) {
            let next = options[index].0
            if selection != next { selection = next }
        } else if index == options.count {
            extra?.action()
        }
    }

    private func navigate(_ press: KeyPress) -> KeyPress.Result {
        guard count > 0 else { return .ignored }
        let current = cursor ?? options.firstIndex { $0.0 == selection }
        switch press.key {
        case .home: cursor = 0
        case .end: cursor = count - 1
        case .downArrow: cursor = min(count - 1, (current ?? -1) + 1)
        case .upArrow: cursor = max(0, (current ?? count) - 1)
        case .return, .space: if let current { choose(current) }
        case .escape: close()
        default:
            guard press.modifiers.intersection([.control, .command, .option]).isEmpty,
                press.characters.first?.isLetter == true || press.characters.first?.isNumber == true
            else { return .ignored }
            let now = Date()
            prefix = (now.timeIntervalSince(lastTyped) < 0.8 ? prefix : "") + press.characters
            lastTyped = now
            if let index = options.firstIndex(where: {
                $0.1.localizedStandardRange(of: prefix)?.lowerBound == $0.1.startIndex
            }) {
                cursor = index
            }
        }
        return .handled
    }
}

struct RillCheckboxStyle: ToggleStyle {
    var iconOnly = false
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.colorScheme) private var scheme
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let marked = configuration.isOn || configuration.isMixed
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        Button {
            configuration.isOn = !configuration.isOn
        } label: {
            HStack(spacing: 7) {
                shape.fill(marked ? accent : Color.primary.opacity(0.045))
                    .overlay {
                        shape.strokeBorder(
                            hovered && enabled
                                ? accent
                                : Color.primary.opacity(
                                    contrast == .increased ? 0.6 : marked ? 0 : 0.28))
                        if marked {
                            Image(systemName: configuration.isMixed ? "minus" : "checkmark")
                                .font(.caption2.bold())
                                .foregroundStyle(scheme == .dark ? Color.black : .white)
                        }
                    }
                    .frame(width: 16, height: 16)
                    .animation(RillMotion.transition(reduceMotion), value: marked)
                if !iconOnly { configuration.label }
            }
            .frame(minWidth: 22, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(showsGlass: false))
        .onHover { hovered = $0 }
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.checkbox) }
    }
}

struct RillSegments<Value: Hashable>: View {
    @SwiftUI.Environment(\.rillRequestAccent) private var requestAccent
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var icons: [Value: String] = [:]
    @FocusState private var focused: Value?
    @SwiftUI.Environment(\.layoutDirection) private var direction

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, label in
                Button {
                    selection = value
                } label: {
                    HStack(spacing: 6) {
                        if let icon = icons[value] {
                            Image(systemName: icon).accessibilityHidden(true)
                        }
                        Text(label)
                    }.font(.callout.weight(.medium)).lineLimit(1)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: RillControlSize.compact.height)
                        .foregroundStyle(
                            selection == value ? requestAccent ?? Color.primary : Color.secondary
                        )
                        .rillSelection(selection == value)
                        .padding(.horizontal, 1).padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle(showsGlass: false))
                .focused($focused, equals: value)
                .onMoveCommand { move in
                    guard move == .left || move == .right,
                        let index = options.firstIndex(where: { $0.0 == value })
                    else { return }
                    let next = index + ((move == .right) == (direction == .leftToRight) ? 1 : -1)
                    guard options.indices.contains(next) else { return }
                    selection = options[next].0
                    focused = selection
                }
            }
        }
        .padding(.horizontal, 2)
        .modifier(GlassSelectionGroup(selection: selection))
        .background { SelectionTrack() }
        .accessibilityRepresentation {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.0) { value, label in Text(label).tag(value) }
            }.pickerStyle(.segmented)
        }
    }
}

struct RillStepper: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    var unit = ""

    // Preview can start at 1 KiB, then advances in multiples of 128 KiB.
    private func decrease() {
        value = max(range.lowerBound, ((value - 1) / step) * step)
    }
    private func increase() {
        value = min(range.upperBound, (value / step + 1) * step)
    }

    var body: some View {
        HStack(spacing: RillSpacing.controls) {
            Text(title)
            Spacer(minLength: 0)
            Text(unit.isEmpty ? "\(value)" : "\(value) \(unit)")
                .font(.callout.monospacedDigit().weight(.medium)).fixedSize()
            HStack(spacing: 0) {
                Button(action: decrease) {
                    Image(systemName: "minus")
                }
                .disabled(value <= range.lowerBound).accessibilityLabel("Decrease \(title)")
                Divider().frame(height: 14)
                Button(action: increase) {
                    Image(systemName: "plus")
                }
                .disabled(value >= range.upperBound).accessibilityLabel("Increase \(title)")
            }
            .buttonStyle(RillButtonStyle(emphasis: .quiet, size: .compactIcon))
            .buttonRepeatBehavior(.enabled)
            .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value) \(unit)")
        .accessibilityAdjustableAction { change in
            switch change {
            case .increment: if value < range.upperBound { increase() }
            case .decrement: if value > range.lowerBound { decrease() }
            @unknown default: break
            }
        }
    }
}
