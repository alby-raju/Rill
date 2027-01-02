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
        .rillExplain(RillTerm.choice(title, value: value))
    }
}

extension RillTerm {
    /// Inspect the selection only for pickers whose choices are built into Rill.
    static func choice(_ title: String, value: String) -> String {
        switch title {
        case "Protocol", "Server verification": return value
        case "Filter": return value.hasSuffix("XPath") ? "XPath" : "JSONPath"
        case "Body type": return RillTerm.named(value)?.title ?? "Body"
        case "Saved TLS profile", "TLS profile": return "Certificate verification"
        case "Content type": return "Content-Type"
        case "Assertion kind": return "Assertions"
        case "Extraction kind": return "Capture variables"
        default: return title
        }
    }
}

/// Keep the same picker interaction for the method, overflow tabs and form fields.
struct RillChoiceButton<Value: Hashable, Label: View>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var optionColor: ((Value) -> Color)?
    var optionDetail: ((Value) -> String)?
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
        .overlay { RillChoiceFeedback(value: selection) }
        .accessibilityLabel(title)
        .accessibilityHint("Show choices")
        #if DEBUG
            .background {
                if RillPreview.checkingControls || RillPreview.checkingTools {
                    ControlProbe(name: "picker." + title)
                }
            }
        #endif
        .rillDropdown(isPresented: $showing) { limit, close in
            RillChoiceList(
                title: title, selection: $selection, options: options, optionColor: optionColor,
                optionDetail: optionDetail, extra: extra, maxHeight: limit, close: close)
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
    var optionDetail: ((Value) -> String)?
    var extra: (title: String, action: () -> Void)?
    let maxHeight: CGFloat
    let close: () -> Void
    @ViewState private var cursor: Int?
    @ViewState private var position = ScrollPosition(idType: Int.self)
    @ViewState private var hovered: Int?
    @ViewState private var prefix = ""
    @ViewState private var lastTyped = Date.distantPast
    @FocusState private var focused: Bool
    private var rowHeight: CGFloat { optionDetail == nil ? RillControlSize.standard.height : 54 }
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
        .padding(8).frame(
            width: optionDetail != nil ? 350 : (options.contains { $0.1.count > 23 } ? 320 : 240)
        )
        .accessibilityLabel(title)
        .focusable().focusEffectDisabled().focused($focused)
        .onAppear { focused = true }
        .onExitCommand(perform: close)
        .onKeyPress(action: navigate)
        #if DEBUG
            .background {
                if RillPreview.checkingControls || RillPreview.checkingTools {
                    ControlProbe(name: "choices")
                }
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
                if custom { Image(systemName: "plus").foregroundStyle(accent) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundStyle(custom ? accent : (color ?? .primary))
                        .lineLimit(custom ? nil : 1).truncationMode(.middle)
                    if !custom, let optionDetail {
                        Text(optionDetail(options[index].0)).font(.callout)
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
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
                if RillPreview.checkingControls || RillPreview.checkingTools {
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
        let shape = RoundedRectangle(cornerRadius: 5.5, style: .continuous)
        Button {
            configuration.isOn = !configuration.isOn
        } label: {
            HStack(spacing: 7) {
                shape.fill((marked ? accent : RillPalette.response).gradient)
                    .overlay {
                        shape.strokeBorder(
                            hovered && enabled
                                ? accent
                                : Color.primary.opacity(
                                    contrast == .increased ? 0.68 : marked ? 0.12 : 0.32),
                            lineWidth: 1.25)
                        if marked {
                            Image(systemName: configuration.isMixed ? "minus" : "checkmark")
                                .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(scheme == .dark ? Color.black : .white)
                        }
                    }
                    .frame(width: 17, height: 17)
                    .shadow(color: accent.opacity(marked && enabled ? 0.18 : 0), radius: 2, y: 1)
                    .animation(RillMotion.transition(reduceMotion), value: marked)
                if !iconOnly { configuration.label }
            }
            .frame(minWidth: 22, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(showsGlass: false))
        .onHover { hovered = $0 }
        .opacity(enabled ? 1 : 0.48)
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.checkbox) }
    }
}

/// Use the same switch in settings, request rows and the compact environment toolbar.
struct RillSwitchStyle: ToggleStyle {
    var iconOnly = false
    @SwiftUI.Environment(\.rillControlAccent) private var accent
    @SwiftUI.Environment(\.isEnabled) private var enabled
    @SwiftUI.Environment(\.colorSchemeContrast) private var contrast
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let active = configuration.isOn
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                if !iconOnly { configuration.label }
                Capsule()
                    .fill((active ? accent : Color.secondary.opacity(0.26)).gradient)
                    .overlay {
                        Capsule().strokeBorder(
                            hovered && enabled
                                ? accent
                                : Color.primary.opacity(contrast == .increased ? 0.62 : 0.18))
                    }
                    .overlay(alignment: active ? .trailing : .leading) {
                        Circle().fill(Color.white)
                            .shadow(color: .black.opacity(0.26), radius: 1.5, y: 1)
                            .frame(width: 16, height: 16).padding(2)
                    }
                    .frame(width: 34, height: 20)
                    .animation(RillMotion.transition(reduceMotion), value: active)
            }
            .frame(minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(RillInlineButtonStyle(showsGlass: false))
        .onHover { hovered = $0 }
        .opacity(enabled ? 1 : 0.48)
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.switch) }
    }
}

struct RillSegments<Value: Hashable>: View {
    @SwiftUI.Environment(\.rillRequestAccent) private var requestAccent
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                            Image(systemName: icon)
                                .scaleEffect(
                                    selection == value || !RillMotion.enabled(reduceMotion)
                                        ? 1 : 0.92
                                )
                                .animation(
                                    RillMotion.selection(reduceMotion), value: selection == value
                                )
                                .accessibilityHidden(true)
                        }
                        Text(label)
                    }.font(.callout.weight(.medium))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, minHeight: RillControlSize.compact.height)
                        .foregroundStyle(
                            selection == value
                                ? requestAccent ?? RillPalette.accent : Color.secondary
                        )
                        .rillSelection(selection == value)
                        .padding(.horizontal, 1).padding(.vertical, 3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(RillInlineButtonStyle(showsGlass: false))
                .rillExplain(label)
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

    var body: some View {
        HStack(spacing: RillSpacing.controls) {
            Text(title).rillExplain(title)
            Spacer(minLength: 0)
            RillValueControl(
                title: title, value: $value, range: range, step: step, unit: unit,
                probe: "stepper." + title)
        }
    }
}
